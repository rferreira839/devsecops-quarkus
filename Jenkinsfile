pipeline {
  agent any

  environment {
    REGISTRY_HOST   = 'localhost:5112'
    IMAGE_NAME      = 'quarkus-demo'
    IMAGE_TAG       = '0.1.0'
    IMAGE_LOCAL     = "${env.REGISTRY_HOST}/${env.IMAGE_NAME}:${env.IMAGE_TAG}"
    IMAGE_CLUSTER   = "k3d-reglocal:5112/${env.IMAGE_NAME}:${env.IMAGE_TAG}"
    TRIVY_SEVERITY  = 'HIGH,CRITICAL'
    SEMGREP_CONFIG  = 'p/ci'
  }

  options { timestamps(); skipDefaultCheckout false }

  stages {
    stage('Checkout') {
      steps { checkout scm }
    }

    // ↓↓↓ NOVO: resolve SRC_DIR e caminho do HOST para o workspace
    stage('Resolve Paths') {
      steps {
        sh '''
          set -e

          # 1) Onde está o pom.xml?
          if [ -f app/pom.xml ]; then SRC_DIR="app"; else SRC_DIR="."; fi
          echo "$SRC_DIR" > .srcdir
          echo "SRC_DIR=$SRC_DIR"

          # 2) Caminho do workspace no container e path equivalente no HOST
          #    - O volume jenkins_home fica em /var/lib/docker/volumes/jenkins_home/_data
          CONTAINER_WS="$PWD"
          HOST_ROOT="/var/lib/docker/volumes/jenkins_home/_data"
          HOST_WS="${HOST_ROOT}${CONTAINER_WS#/var/jenkins_home}"
          echo "$HOST_WS" > .hostws

          echo "Container WS: $CONTAINER_WS"
          echo "Host WS.....: $HOST_WS"

          # Só para debug inicial
          ls -la
        '''
      }
    }

    stage('Build & Unit Tests (Maven)') {
      steps {
        sh '''
          set -e
          SRC_DIR=$(cat .srcdir)
          HOST_WS=$(cat .hostws)
          echo "Usando SRC_DIR=$SRC_DIR"
          echo "Montando do HOST: $HOST_WS"

          docker run --rm -v "$HOST_WS":/repo -w "/repo/$SRC_DIR" \
            maven:3.9-eclipse-temurin-17 \
            mvn -B -DskipTests=false clean package
        '''
      }
      post {
        always {
          script {
            def srcdir = fileExists('.srcdir') ? readFile('.srcdir').trim() : '.'
            junit allowEmptyResults: true, testResults: "${srcdir}/**/surefire-reports/*.xml"
          }
        }
      }
    }

    stage('Build Docker Image') {
      steps {
        sh '''
          set -e

          HOST_WS=$(cat .hostws)
          echo "[Build Image] HOST_WS...............: $HOST_WS"
          echo "[Build Image] Dockerfile (host).....: $HOST_WS/docker/Dockerfile"
          echo "[Build Image] App target (host).....: $HOST_WS/app/target/quarkus-app"

          # 1) Checagens de sanidade (com mensagens claras)
          if [ ! -d "$HOST_WS" ]; then
            echo "[ERRO] HOST_WS nao existe: $HOST_WS"
            exit 2
          fi

          if [ ! -f "$HOST_WS/docker/Dockerfile" ]; then
            echo "[ERRO] Dockerfile nao encontrado em: $HOST_WS/docker/Dockerfile"
            echo "[INFO] Conteudo de $HOST_WS/docker :"
            ls -la "$HOST_WS/docker" || true
            exit 2
          fi

          if [ ! -d "$HOST_WS/app/target/quarkus-app" ]; then
            echo "[ERRO] quarkus-app nao encontrado em: $HOST_WS/app/target/quarkus-app"
            echo "[INFO] Listando $HOST_WS/app/target :"
            ls -la "$HOST_WS/app/target" || true
            exit 2
          fi

          echo "[INFO] Listando raiz do contexto:"
          ls -la "$HOST_WS" | sed -n '1,200p'
          echo "[INFO] Listando docker/:"
          ls -la "$HOST_WS/docker" | sed -n '1,200p'
          echo "[INFO] Listando app/target/:"
          ls -la "$HOST_WS/app/target" | sed -n '1,200p'

          # 2) Build propriamente dito (usando o caminho do HOST como contexto)
          export DOCKER_BUILDKIT=1
          docker build --progress=plain \
            -t ${IMAGE_NAME}:${IMAGE_TAG} \
            -f "$HOST_WS/docker/Dockerfile" \
            "$HOST_WS"

          # 3) Tag para o registry local
          docker tag ${IMAGE_NAME}:${IMAGE_TAG} ${IMAGE_LOCAL}
        '''
      }
    }


    stage('SAST (Semgrep)') {
      steps {
        sh '''
          set -e
          SRC_DIR=$(cat .srcdir)
          HOST_WS=$(cat .hostws)

          echo "Semgrep usando SRC_DIR=$SRC_DIR"
          docker run --rm -v "$HOST_WS/$SRC_DIR":/src \
            returntocorp/semgrep:latest \
            semgrep ci --config ${SEMGREP_CONFIG} --error
        '''
      }
    }

    stage('Dependency Scan (OWASP DC)') {
      steps {
        sh '''
          set -e
          SRC_DIR=$(cat .srcdir)
          HOST_WS=$(cat .hostws)

          # Pastas de saída/ cache precisam existir no HOST
          mkdir -p reports depcache

          docker run --rm \
            -v "$HOST_WS/$SRC_DIR":/src \
            -v "$HOST_WS/depcache":/usr/share/dependency-check/data \
            -v "$HOST_WS/reports":/report \
            owasp/dependency-check:latest \
            --scan /src --format "HTML" --out /report --failOnCVSS 7
        '''
      }
      post {
        always {
          publishHTML(target: [
            allowMissing: true,
            alwaysLinkToLastBuild: true,
            keepAll: true,
            reportDir: 'reports',
            reportFiles: 'dependency-check-report.html',
            reportName: 'Dependency-Check Report'
          ])
        }
      }
    }

    stage('Image Scan (Trivy)') {
      steps {
        sh '''
          set -e
          docker run --rm aquasec/trivy:latest image \
            --exit-code 1 \
            --severity ${TRIVY_SEVERITY} \
            ${IMAGE_LOCAL}
        '''
      }
    }

    stage('Push Image to Local Registry') {
      steps {
        sh 'docker push ${IMAGE_LOCAL}'
      }
    }

    stage('Deploy to DES') {
      steps {
        sh '''
          set -e
          kubectl get ns des >/dev/null 2>&1 || kubectl create ns des
          # Aqui o kubectl lê os manifests do workspace do CONTAINER (normal)
          kubectl apply -k deploy/overlays/des
          kubectl -n des rollout status deploy/quarkus-demo --timeout=180s
        '''
      }
    }

    stage('Approval to Deploy PRD') {
      steps {
        script {
          timeout(time: 10, unit: 'MINUTES') {
            input message: 'Aprovar deploy em PRD?', ok: 'Aprovar'
          }
        }
      }
    }

    stage('Deploy to PRD') {
      steps {
        sh '''
          set -e
          kubectl get ns prd >/dev/null 2>&1 || kubectl create ns prd
          kubectl apply -k deploy/overlays/prd
          kubectl -n prd rollout status deploy/quarkus-demo --timeout=180s
        '''
      }
    }
  }

  post {
    always {
      archiveArtifacts artifacts: 'reports/**', allowEmptyArchive: true
    }
  }
}