# Entrega do Desafio DevSecOps — Quarkus Demo

## 1. Visão geral
- App: Quarkus REST (`/hello`)
- Cluster: k3d com namespaces `des` e `prd`
- Ingress Controller: Traefik
- Registry: push via `host.docker.internal:5112`, pull no cluster via `k3d-registry.localhost:5000`
- Pipeline: Jenkins (build → scan → deploy DES → gate de promoção → deploy PRD)

## 2. Pipeline (Jenkins)
- **Build (Maven)**: `maven:3.9-eclipse-temurin-17`, testes habilitados
- **Image**: build multi-stage (`docker/Dockerfile`)
- **Trivy**: cache offline, relatório sempre; gate parametrizável `GATE_LEVEL`
- **Deploy**:
  - DES: `k8s/overlays/des` → rollout e verificação
  - Gate (`PROMOTE_TO_PRD` + input manual)
  - PRD: `k8s/overlays/prd` → rollout e verificação

## 3. Evidências principais
- **Imagens deployadas**  
  - DES: veja `docs/EVIDENCIAS/image_des.txt` (➡️ exemplo: `k3d-registry.localhost:5000/quarkus-demo:0.1.64`)
  - PRD: veja `docs/EVIDENCIAS/image_prd.txt`
- **Saúde dos namespaces**  
  - DES: `docs/EVIDENCIAS/kubectl_des_get_all.txt`  
  - PRD: `docs/EVIDENCIAS/kubectl_prd_get_all.txt`
- **Ingress**  
  - YAML: `docs/EVIDENCIAS/ing_prd.yaml`
  - Teste: `docs/EVIDENCIAS/curl_prd_ingress.txt` (conteúdo esperado: `hello`)
- **Serviços**  
  - DES: `docs/EVIDENCIAS/curl_des_service.txt` → `hello`
  - PRD: `docs/EVIDENCIAS/curl_prd_service.txt` → `hello`
- **Port-forward logs**  
  - `pf_des_svc.*`, `pf_prd_svc.*`, `pf_traefik.*`
- **Trivy**  
  - JSON: `docs/EVIDENCIAS/trivy_image_des.json` (HIGH/CRITICAL tratados conforme `GATE_LEVEL`)

## 4. Como reproduzir localmente (resumo)
```bash
# DES
kubectl -n des port-forward svc/quarkus-demo 18081:80
# em outro terminal:
curl http://127.0.0.1:18081/hello

# PRD via Ingress (Traefik)
kubectl -n kube-system port-forward svc/traefik 18080:80
curl -H "Host: localhost" http://127.0.0.1:18080/prd/hello
