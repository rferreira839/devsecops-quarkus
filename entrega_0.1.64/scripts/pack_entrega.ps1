param(
  [Parameter(Mandatory = $true)]
  [string]$Version,
  [string]$OutputDir = "dist",
  [switch]$Slim  # <= 2MB pack
)

$ErrorActionPreference = "Stop"

function Ensure-Dir([string]$p) {
  if (-not (Test-Path $p)) { New-Item -ItemType Directory -Force -Path $p | Out-Null }
}
function Copy-IfExists([string]$src, [string]$dst) {
  if (Test-Path $src) { Copy-Item $src $dst -Recurse -Force }
}

# --- Checagens mínimas ---
if (-not (Test-Path "Jenkinsfile"))                 { throw "Jenkinsfile nao encontrado." }
if (-not (Test-Path "docker\Dockerfile"))           { throw "docker\Dockerfile nao encontrado." }
if (-not (Test-Path "docs\EVIDENCIAS"))             { throw "docs\EVIDENCIAS nao encontrada. Rode a captura antes." }

# Fonte de manifests: k8s/ (preferencial) ou deploy/
$ManifSrc = $null
if (Test-Path "k8s")        { $ManifSrc = "k8s" }
elseif (Test-Path "deploy") { $ManifSrc = "deploy" }

# --- Preparação ---
Ensure-Dir $OutputDir
$StageRoot = Join-Path $OutputDir ("entrega_" + $Version)
if (Test-Path $StageRoot) { Remove-Item $StageRoot -Recurse -Force }
Ensure-Dir $StageRoot

# 1) Documentação (geramos um MD leve que cobre os requisitos)
$docPath = "docs\ENTREGA.md"
$docContent = @"
# DevSecOps — Entrega v$Version

## Passo a passo (instalação e execução)
- Docker Desktop + k3d + kubectl + Jenkins (container)
- Cluster: \`k3d devsecops\` com namespaces **des** e **prd**
- Registry local: push em **host.docker.internal:5112** / pull no cluster via **k3d-registry.localhost:5000**
- Build: Maven (Quarkus Java 17) + Docker multi-stage (base **eclipse-temurin:17-jre**)
- Pipeline Jenkins: Checkout → Build & Push → Trivy (gate configurável) → Deploy DES → (Aprovação) → Deploy PRD

## Comandos utilizados (amostra)
- Build: \`mvn -B -DskipTests=false clean package\`
- Docker: \`docker build -t <REG>:<tag> -f docker/Dockerfile . && docker push\`
- Deploy/rollout: \`kubectl -n <env> set image ... && kubectl -n <env> rollout status ...\`
- Validações: \`curl\` em **DES** (port-forward) e **PRD** (Ingress/Traefik)

## Estratégia de versionamento
- Imagem: \`quarkus-demo:0.1.\${BUILD_NUMBER}\`
- Registry: push **host.docker.internal:5112**, pull **k3d-registry.localhost:5000**
- Commit SHA salvo em \`docs/EVIDENCIAS/commit_sha.txt\`

## Como validar que está rodando
1) **DES (service/port-forward)**: conteúdo de \`curl_des_service.txt\` deve ser **hello**  
2) **PRD (Ingress/Traefik)**: conteúdo de \`curl_prd_ingress.txt\` deve responder OK  
3) Manifests/Ingress: \`ingress_des.yaml\`, \`ingress_prd.yaml\`  
4) Eventos: \`events_des.txt\`, \`events_prd.txt\`

## Ferramentas (locais)
- Docker Desktop 4.44.3; k3d; kubectl; Jenkins; Trivy

## Ambiente
- Namespaces: **des**, **prd**; IngressClass **traefik**  
- Base image: https://hub.docker.com/_/eclipse-temurin  
- Código app (quickstart base): https://github.com/quarkusio/quarkus-quickstarts/tree/main/getting-started

## Boas práticas aplicadas
- Gate de vulnerabilidade (Trivy) configurável via parâmetro
- SBOM/Scan podem ser gerados fora do pacote para manter \<= 2MB
- Infra como código (manifests em \`$($ManifSrc ?? 'deploy')\`), CI/CD declarativo no \`Jenkinsfile\`
"@
Ensure-Dir "docs"
$docContent | Out-File $docPath -Encoding UTF8

# 2) Núcleo do pacote (sempre leve)
Copy-Item "Jenkinsfile" "$StageRoot\" -Force
Ensure-Dir "$StageRoot\docker"
Copy-Item "docker\Dockerfile" "$StageRoot\docker\" -Force

# Manifests
if ($ManifSrc) {
  Ensure-Dir "$StageRoot\k8s"
  Copy-Item "$ManifSrc\*" "$StageRoot\k8s\" -Recurse -Force
}

# 3) Evidências essenciais (somente textos pequenos)
Ensure-Dir "$StageRoot\docs\EVIDENCIAS"
$keep = @(
  "docs\EVIDENCIAS\commit_sha.txt",
  "docs\EVIDENCIAS\image_des.txt",
  "docs\EVIDENCIAS\image_prd.txt",
  "docs\EVIDENCIAS\curl_des_service.txt",
  "docs\EVIDENCIAS\curl_prd_ingress.txt",
  "docs\EVIDENCIAS\ingress_des.yaml",
  "docs\EVIDENCIAS\ingress_prd.yaml",
  "docs\EVIDENCIAS\events_des.txt",
  "docs\EVIDENCIAS\events_prd.txt",
  "docs\EVIDENCIAS\ns_list.txt",
  "docs\EVIDENCIAS\kubectl_version.txt",
  "docs\EVIDENCIAS\docker_version.txt"
) | Where-Object { Test-Path $_ }
Copy-Item $keep "$StageRoot\docs\EVIDENCIAS\" -Force

# 4) Doc final no pacote
Ensure-Dir "$StageRoot\docs"
Copy-Item $docPath "$StageRoot\docs\ENTREGA.md" -Force

# (Opcional normal) – copiar fonte e scans
if (-not $Slim) {
  # Código-fonte (ok, ainda pequeno)
  if (Test-Path "app") {
    Ensure-Dir "$StageRoot\app"
    Copy-Item "app\*" "$StageRoot\app\" -Recurse -Force
  }
  # Scans podem extrapolar 2MB – copie apenas se quiser um pacote “completo”
  Copy-IfExists "docs\EVIDENCIAS\trivy_vuln_*.json" "$StageRoot\docs\EVIDENCIAS\"
  Copy-IfExists "docs\EVIDENCIAS\sbom_cdx_*.json"   "$StageRoot\docs\EVIDENCIAS\"
}

# 5) Compactação
$ZipPath = Join-Path $OutputDir ("entrega_" + $Version + ".zip")
if (Test-Path $ZipPath) { Remove-Item $ZipPath -Force }
Compress-Archive -Path "$StageRoot\*" -DestinationPath $ZipPath -Force

# 6) Verificação de tamanho (2MB)
$sizeMB = [math]::Round((Get-Item $ZipPath).Length / 1MB, 2)
Write-Host ("Tamanho do ZIP: {0} MB" -f $sizeMB)
if ($sizeMB -gt 2) {
  throw "Pacote excedeu 2MB (atual: ${sizeMB} MB). Rode novamente com -Slim ou remova evidencias pesadas."
}

Write-Host "Pacote gerado: $ZipPath" -ForegroundColor Green
