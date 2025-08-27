# DevSecOps â€” Entrega v0.1.64

## Passo a passo (instalaÃ§Ã£o e execuÃ§Ã£o)
- Docker Desktop + k3d + kubectl + Jenkins (container)
- Cluster: \k3d devsecops\ com namespaces **des** e **prd**
- Registry local: push em **host.docker.internal:5112** / pull no cluster via **k3d-registry.localhost:5000**
- Build: Maven (Quarkus Java 17) + Docker multi-stage (base **eclipse-temurin:17-jre**)
- Pipeline Jenkins: Checkout â†’ Build & Push â†’ Trivy (gate configurÃ¡vel) â†’ Deploy DES â†’ (AprovaÃ§Ã£o) â†’ Deploy PRD

## Comandos utilizados (amostra)
- Build: \mvn -B -DskipTests=false clean package\
- Docker: \docker build -t <REG>:<tag> -f docker/Dockerfile . && docker push\
- Deploy/rollout: \kubectl -n <env> set image ... && kubectl -n <env> rollout status ...\
- ValidaÃ§Ãµes: \curl\ em **DES** (port-forward) e **PRD** (Ingress/Traefik)

## EstratÃ©gia de versionamento
- Imagem: \quarkus-demo:0.1.\\
- Registry: push **host.docker.internal:5112**, pull **k3d-registry.localhost:5000**
- Commit SHA salvo em \docs/EVIDENCIAS/commit_sha.txt\

## Como validar que estÃ¡ rodando
1) **DES (service/port-forward)**: conteÃºdo de \curl_des_service.txt\ deve ser **hello**  
2) **PRD (Ingress/Traefik)**: conteÃºdo de \curl_prd_ingress.txt\ deve responder OK  
3) Manifests/Ingress: \ingress_des.yaml\, \ingress_prd.yaml\  
4) Eventos: \events_des.txt\, \events_prd.txt\

## Ferramentas (locais)
- Docker Desktop 4.44.3; k3d; kubectl; Jenkins; Trivy

## Ambiente
- Namespaces: **des**, **prd**; IngressClass **traefik**  
- Base image: https://hub.docker.com/_/eclipse-temurin  
- CÃ³digo app (quickstart base): https://github.com/quarkusio/quarkus-quickstarts/tree/main/getting-started

## Boas prÃ¡ticas aplicadas
- Gate de vulnerabilidade (Trivy) configurÃ¡vel via parÃ¢metro
- SBOM/Scan podem ser gerados fora do pacote para manter \<= 2MB
- Infra como cÃ³digo (manifests em \$(deploy ?? 'deploy')\), CI/CD declarativo no \Jenkinsfile\
