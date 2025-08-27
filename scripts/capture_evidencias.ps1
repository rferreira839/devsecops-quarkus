param(
  [switch]$Clean,
  [switch]$RefreshEvents   # <--- novo
)

$ErrorActionPreference = 'Stop'

function Ensure-Dir([string]$Path) {
  if (-not (Test-Path $Path)) {
    New-Item -ItemType Directory -Path $Path | Out-Null
  }
}

function Test-PortOpen([string]$HostName, [int]$Port) {
  $client = New-Object System.Net.Sockets.TcpClient
  try {
    $iar = $client.BeginConnect($HostName, $Port, $null, $null)
    $ok  = $iar.AsyncWaitHandle.WaitOne(500)
    if ($ok) { $client.EndConnect($iar); return $true } else { return $false }
  } catch { return $false } finally { $client.Close() }
}

function Kill-StalePortForwards {
  try {
    Get-Process kubectl -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
  } catch {}
  $ports = 18081,19081,20081,28081,29081,30081,18080,19080,20080
  foreach ($p in $ports) {
    try {
      Get-NetTCPConnection -LocalPort $p -ErrorAction SilentlyContinue |
        ForEach-Object { Stop-Process -Id $_.OwningProcess -Force -ErrorAction SilentlyContinue }
    } catch {}
  }
}

function Clean-Evidencias {
  param([string]$Path)
  if (-not (Test-Path $Path)) { return }
  for ($i=0; $i -lt 5; $i++) {
    try { Remove-Item $Path -Recurse -Force -ErrorAction Stop; return }
    catch { Start-Sleep -Seconds 2 }
  }
  try { Rename-Item $Path "$($Path)_old_$(Get-Date -Format 'yyyyMMdd_HHmmss')" -ErrorAction Stop } catch {}
}

function Start-PortForward {
  param(
    [Parameter(Mandatory)] [string]$Namespace,
    [Parameter(Mandatory)] [string]$Service,
    [Parameter(Mandatory)] [int[]]$PreferredPorts,
    [Parameter(Mandatory)] [int]$TargetPort,
    [Parameter(Mandatory)] [string]$OutLog,
    [Parameter(Mandatory)] [string]$ErrLog
  )
  foreach ($p in $PreferredPorts) {
    if (-not (Test-PortOpen -HostName '127.0.0.1' -Port $p)) {
      $args = "-n $Namespace port-forward svc/$Service $p`:$TargetPort"
      Write-Host "Iniciando port-forward: kubectl $args"
      $proc = Start-Process -FilePath "kubectl" -ArgumentList $args `
        -WindowStyle Hidden `
        -RedirectStandardOutput $OutLog `
        -RedirectStandardError  $ErrLog `
        -PassThru
      Start-Sleep -Seconds 2
      if (Test-PortOpen -HostName '127.0.0.1' -Port $p) {
        return @{ Proc = $proc; Port = $p }
      } else {
        if ($proc -and -not $proc.HasExited) { Stop-Process -Id $proc.Id -Force }
      }
    }
  }
  throw "Nenhuma porta local disponível dentre: $($PreferredPorts -join ', ')"
}

function Save-Curl {
  param(
    [Parameter(Mandatory)][string]$CommandLine,   # ex.: -H "Host: localhost" http://127.0.0.1:18080/prd/hello
    [Parameter(Mandatory)][string]$OutFile
  )
  cmd /c "curl.exe -sS $CommandLine > ""$OutFile"" 2>&1"
}

# ---------- Execução ----------
# Mata PFs pendentes sempre que rodar (evita lock nos logs)
Kill-StalePortForwards

Ensure-Dir "docs"
if ($Clean) {
  Write-Host "Limpando pasta docs\EVIDENCIAS ..."
  Clean-Evidencias -Path "docs\EVIDENCIAS"
}
Ensure-Dir "docs\EVIDENCIAS"
$E = "docs\EVIDENCIAS"

# 1) Capturas kubectl (sobrescreve)
kubectl get ns | Out-File "$E\kubectl_get_ns.txt" -Encoding utf8
kubectl -n des get deploy quarkus-demo  -o jsonpath="{.spec.template.spec.containers[0].image}" | Out-File "$E\image_des.txt" -Encoding utf8
kubectl -n prd get deploy quarkus-demo  -o jsonpath="{.spec.template.spec.containers[0].image}" | Out-File "$E\image_prd.txt" -Encoding utf8
kubectl -n des get all -o wide | Out-File "$E\kubectl_des_get_all.txt" -Encoding utf8
kubectl -n prd get all -o wide | Out-File "$E\kubectl_prd_get_all.txt" -Encoding utf8
kubectl -n des get deploy quarkus-demo -o yaml | Out-File "$E\deploy_des.yaml" -Encoding utf8
kubectl -n prd get deploy quarkus-demo -o yaml | Out-File "$E\deploy_prd.yaml" -Encoding utf8
kubectl -n des get svc quarkus-demo    -o yaml | Out-File "$E\svc_des.yaml"    -Encoding utf8
kubectl -n prd get svc quarkus-demo    -o yaml | Out-File "$E\svc_prd.yaml"    -Encoding utf8
try { kubectl -n des get ing quarkus-demo -o yaml | Out-File "$E\ing_des.yaml" -Encoding utf8 } catch { '' | Out-File "$E\ing_des.yaml" -Encoding utf8 }
try { kubectl -n prd get ing quarkus-demo -o yaml | Out-File "$E\ing_prd.yaml" -Encoding utf8 } catch { '' | Out-File "$E\ing_prd.yaml" -Encoding utf8 }
kubectl -n des get events --sort-by=.lastTimestamp | Out-File "$E\events_des.txt" -Encoding utf8
kubectl -n prd get events --sort-by=.lastTimestamp | Out-File "$E\events_prd.txt" -Encoding utf8

if ($RefreshEvents) {
  Write-Host "Gerando eventos novos em DES e PRD (rollout restart)..."
  foreach ($ns in @("des","prd")) {
    try {
      kubectl -n $ns rollout restart deploy/quarkus-demo | Out-Null
      kubectl -n $ns rollout status  deploy/quarkus-demo --timeout=120s | Out-Null
      Start-Sleep -Seconds 2
      kubectl -n $ns get events --sort-by=.lastTimestamp | Out-File "$E\events_${ns}.txt" -Encoding utf8
    } catch {
      Write-Warning "Falha ao renovar eventos no namespace $ns: $_"
    }
  }
}
# 2) Testes via Service (port-forward)
$pfDes = $null
try {
  $pfDes = Start-PortForward -Namespace des -Service quarkus-demo `
    -PreferredPorts @(18081,19081,20081) -TargetPort 80 `
    -OutLog "$E\pf_des_svc.out.log" -ErrLog "$E\pf_des_svc.err.log"
  Save-Curl "http://127.0.0.1:$($pfDes.Port)/hello" "$E\curl_des_service.txt"
} finally {
  if ($pfDes -and $pfDes.Proc -and -not $pfDes.Proc.HasExited) { Stop-Process -Id $pfDes.Proc.Id -Force }
}

$pfPrd = $null
try {
  $pfPrd = Start-PortForward -Namespace prd -Service quarkus-demo `
    -PreferredPorts @(28081,29081,30081) -TargetPort 80 `
    -OutLog "$E\pf_prd_svc.out.log" -ErrLog "$E\pf_prd_svc.err.log"
  Save-Curl "http://127.0.0.1:$($pfPrd.Port)/hello" "$E\curl_prd_service.txt"
} finally {
  if ($pfPrd -and $pfPrd.Proc -and -not $pfPrd.Proc.HasExited) { Stop-Process -Id $pfPrd.Proc.Id -Force }
}

# 3) Teste via Ingress (Traefik)
$pfTr = $null
try {
  $pfTr = Start-PortForward -Namespace kube-system -Service traefik `
    -PreferredPorts @(18080,19080,20080) -TargetPort 80 `
    -OutLog "$E\pf_traefik.out.log" -ErrLog "$E\pf_traefik.err.log"

  Save-Curl "-H `"Host: localhost`" http://127.0.0.1:$($pfTr.Port)/prd/hello" "$E\curl_prd_ingress.txt"
  $content = Get-Content "$E\curl_prd_ingress.txt" -Raw
  if ($content -match '404') {
    Save-Curl "-H `"Host: localhost`" http://127.0.0.1:$($pfTr.Port)/hello" "$E\curl_prd_ingress.txt"
  }
} finally {
  if ($pfTr -and $pfTr.Proc -and -not $pfTr.Proc.HasExited) { Stop-Process -Id $pfTr.Proc.Id -Force }
}

Write-Host "`nEvidências atualizadas em: $E"
