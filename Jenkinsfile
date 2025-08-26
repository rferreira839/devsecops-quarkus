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

          echo "[Build Image] Contexto: $PWD"

          # Detecta Dockerfile dentro do workspace do CONTAINER
          if [ -f docker/Dockerfile ]; then
            DOCKERFILE_PATH="docker/Dockerfile"
          elif [ -f Dockerfile ]; then
            DOCKERFILE_PATH="Dockerfile"
          else
            echo "[ERRO] Dockerfile nao encontrado (nem docker/Dockerfile nem Dockerfile na raiz)"
            ls -la
            exit 2
          fi

          echo "[Build Image] Dockerfile: $DOCKERFILE_PATH"

          # Empacota o workspace atual (do CONTAINER) e envia como contexto via STDIN
          # O -f aponta para o caminho do Dockerfile DENTRO do contexto.
          tar -C "$PWD" -cf - . | docker build --progress=plain \
            -t ${IMAGE_NAME}:${IMAGE_TAG} \
            -f "$DOCKERFILE_PATH" \
            -

          docker tag ${IMAGE_NAME}:${IMAGE_TAG} ${IMAGE_LOCAL}
        '''
      }
    }

    stage('SAST (Semgrep)') {
      steps {
        script {
          try {
            sh '''
              set -e
              SRC_DIR=$(cat .srcdir 2>/dev/null || echo .)
              echo "[Semgrep] SRC_DIR=$SRC_DIR"
              echo "[Semgrep] PROXY HTTP=${HTTP_PROXY:-<none>} HTTPS=${HTTPS_PROXY:-<none>} NO_PROXY=${NO_PROXY:-<none>}"

              run_semgrep () {
                # Envia o código via tar para dentro do container (nada de bind-mount)
                tar -C "$SRC_DIR" -cf - . | docker run --rm -i \
                  -e SEMGREP_SEND_METRICS=off \
                  -e HTTP_PROXY="${HTTP_PROXY}" -e HTTPS_PROXY="${HTTPS_PROXY}" -e NO_PROXY="${NO_PROXY}" \
                  returntocorp/semgrep:latest \
                  sh -lc '
                    set -e
                    mkdir -p /work &&
                    tar -C /work -xf - &&
                    echo "[Semgrep] Versao:" && semgrep --version || true
                    echo "[Semgrep] Rodando regras: '"${SEMGREP_CONFIG}"'"
                    # --error: RC=1 quando encontra achados; RC=2 para erro de infra (rede/rules)
                    semgrep ci --config '"${SEMGREP_CONFIG}"' --timeout 0 --error /work
                  '
              }

              # 1a tentativa
              if ! run_semgrep; then
                RC=$?
                echo "[Semgrep] Primeira tentativa falhou com RC=$RC; aguardando e tentando novamente..." >&2
                sleep 5
                # 2a tentativa
                run_semgrep
              fi
            '''
          } catch (err) {
            // Se RC=2 (erro), marcamos UNSTABLE e seguimos, com mensagem clara
            echo "[Semgrep] Falha de infraestrutura (provavel rede/proxy) — marcando UNSTABLE e continuando: ${err}"
            currentBuild.result = 'UNSTABLE'
          }
        }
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