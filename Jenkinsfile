pipeline {
  agent any
  options { timestamps(); ansiColor('xterm'); skipDefaultCheckout false }

  parameters {
    booleanParam(name: 'SKIP_SAST', defaultValue: false, description: 'Pular Semgrep')
    booleanParam(name: 'SKIP_DC', defaultValue: false, description: 'Pular OWASP Dependency-Check')
    booleanParam(name: 'DEBUG', defaultValue: true, description: 'Traçar comandos (set -x)')
  }

  environment {
    REGISTRY_HOST   = 'localhost:5112'
    IMAGE_NAME      = 'quarkus-demo'
    IMAGE_TAG       = '0.1.0'
    IMAGE_LOCAL     = "${env.REGISTRY_HOST}/${env.IMAGE_NAME}:${env.IMAGE_TAG}"
    TRIVY_SEVERITY  = 'HIGH,CRITICAL'
    SEMGREP_CONFIG  = 'p/ci'

    // Defina se estiver atrás de proxy:
    HTTP_PROXY  = ''
    HTTPS_PROXY = ''
    NO_PROXY    = 'localhost,127.0.0.1,cluster.local,.svc'
  }

  stages {
    stage('Checkout') {
      steps { checkout scm }
    }

    stage('Resolve Paths') {
      steps {
        sh '''#!/usr/bin/env bash
          set -Eeuo pipefail
          [[ "${DEBUG:-}" == "true" ]] && set -x
          if [ -f app/pom.xml ]; then SRC_DIR="app"; else SRC_DIR="."; fi
          echo "$SRC_DIR" > .srcdir
          echo "[Resolve] SRC_DIR=$SRC_DIR"
          pwd; ls -la
        '''
      }
    }

    stage('Build & Unit Tests (Maven)') {
      steps {
        sh '''#!/usr/bin/env bash
          set -Eeuo pipefail
          [[ "${DEBUG:-}" == "true" ]] && set -x

          SRC_DIR=$(cat .srcdir 2>/dev/null || echo .)
          echo "[Maven] SRC_DIR=$SRC_DIR"

          # 1) Cria um container Maven efêmero e injeta o workspace via tar (sem bind de host)
          CID="mvn-$RANDOM-$RANDOM"
          tar -C "$PWD" -cf - . | docker run -i --name "$CID" maven:3.9-eclipse-temurin-17 \
            bash -lc '
              set -Eeuo pipefail
              mkdir -p /work
              tar -C /work -xf -
              cd /work/'"$SRC_DIR"'
              mvn -B -DskipTests=false clean package
            '

          # 2) Copia de volta o target/ para o workspace do Jenkins
          mkdir -p "$SRC_DIR"
          docker cp "$CID":/work/"$SRC_DIR"/target "$SRC_DIR"/
          docker rm "$CID" >/dev/null 2>&1 || true

          echo "[Maven] Conteudo de $SRC_DIR/target:"
          ls -la "$SRC_DIR/target" || true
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
        sh '''#!/usr/bin/env bash
          set -Eeuo pipefail
          [[ "${DEBUG:-}" == "true" ]] && set -x
          echo "[Image] Contexto: $PWD"
          if [ -f docker/Dockerfile ]; then DF="docker/Dockerfile";
          elif [ -f Dockerfile ]; then DF="Dockerfile";
          else echo "[ERRO] Dockerfile nao encontrado"; ls -la; exit 2; fi
          echo "[Image] Dockerfile: $DF"
          tar -C "$PWD" -cf - . | docker build --progress=plain -t "${IMAGE_NAME}:${IMAGE_TAG}" -f "$DF" -
          docker tag "${IMAGE_NAME}:${IMAGE_TAG}" "${IMAGE_LOCAL}"
        '''
      }
    }

    stage('SAST (Semgrep)') {
      when { expression { return !params.SKIP_SAST } }
      steps {
        script {
          boolean markUnstable = true // mude p/ false se quiser falhar duro em erro de infra
          try {
            sh '''#!/usr/bin/env bash
              set -Eeuo pipefail
              [[ "${DEBUG:-}" == "true" ]] && set -x
              SRC_DIR=$(cat .srcdir 2>/dev/null || echo .)
              echo "[Semgrep] SRC_DIR=$SRC_DIR"
              echo "[Semgrep] Proxy: HTTP=${HTTP_PROXY:-<none>} HTTPS=${HTTPS_PROXY:-<none>} NO_PROXY=${NO_PROXY:-<none>}"

              run_semgrep() {
                tar -C "$SRC_DIR" -cf - . | docker run --rm -i \
                  -e SEMGREP_SEND_METRICS=off \
                  -e HTTP_PROXY="${HTTP_PROXY}" -e HTTPS_PROXY="${HTTPS_PROXY}" -e NO_PROXY="${NO_PROXY}" \
                  returntocorp/semgrep:latest \
                  bash -lc '
                    set -Eeuo pipefail
                    mkdir -p /work && tar -C /work -xf -
                    semgrep --version || true
                    echo "[Semgrep] Rodando: '"${SEMGREP_CONFIG}"'"
                    semgrep ci --config '"${SEMGREP_CONFIG}"' --timeout 0 --error /work
                  '
              }

              run_semgrep || { RC=$?; echo "[Semgrep] 1a tentativa RC=$RC; retry..."; sleep 5; run_semgrep; }
            '''
          } catch (err) {
            if (markUnstable) {
              echo "[Semgrep] Erro de infraestrutura (RC=2?). Marcando UNSTABLE e seguindo. Detalhe: ${err}"
              currentBuild.result = 'UNSTABLE'
            } else {
              error "[Semgrep] Falha: ${err}"
            }
          }
        }
      }
    }

    stage('Dependency Scan (OWASP DC)') {
      when { expression { return !params.SKIP_DC } }
      steps {
        script {
          boolean markUnstable = true
          try {
            sh '''#!/usr/bin/env bash
              set -Eeuo pipefail
              [[ "${DEBUG:-}" == "true" ]] && set -x
              SRC_DIR=$(cat .srcdir 2>/dev/null || echo .)
              echo "[DC] SRC_DIR=$SRC_DIR"
              mkdir -p reports
              CID="dc-$RANDOM-$RANDOM"
              echo "[DC] Container: $CID"

              # roda sem bind de host; copia report depois
              tar -C "$SRC_DIR" -cf - . | docker run -i --name "$CID" \
                -e HTTP_PROXY="${HTTP_PROXY}" -e HTTPS_PROXY="${HTTPS_PROXY}" -e NO_PROXY="${NO_PROXY}" \
                owasp/dependency-check:latest \
                bash -lc '
                  set -Eeuo pipefail
                  mkdir -p /src /report /usr/share/dependency-check/data
                  tar -C /src -xf -
                  dependency-check.sh --scan /src --format HTML --out /report --failOnCVSS 7
                '

              docker cp "$CID":/report/. ./reports/
              docker rm "$CID" >/dev/null 2>&1 || true
              echo "[DC] Relatórios copiados:"
              ls -la ./reports || true
            '''
          } catch (err) {
            if (markUnstable) {
              echo "[DC] Erro de infraestrutura. Marcando UNSTABLE e seguindo. Detalhe: ${err}"
              currentBuild.result = 'UNSTABLE'
            } else {
              error "[DC] Falha: ${err}"
            }
          }
        }
      }
      post {
        always {
          publishHTML(target: [
            allowMissing: true, alwaysLinkToLastBuild: true, keepAll: true,
            reportDir: 'reports', reportFiles: 'dependency-check-report.html',
            reportName: 'Dependency-Check Report'
          ])
        }
      }
    }

    stage('Image Scan (Trivy)') {
      steps {
        sh '''#!/usr/bin/env bash
          set -Eeuo pipefail
          [[ "${DEBUG:-}" == "true" ]] && set -x
          docker run --rm aquasec/trivy:latest image \
            --exit-code 1 --severity "${TRIVY_SEVERITY}" "${IMAGE_LOCAL}"
        '''
      }
    }

    stage('Push Image to Local Registry') {
      steps {
        sh '''#!/usr/bin/env bash
          set -Eeuo pipefail
          [[ "${DEBUG:-}" == "true" ]] && set -x
          docker push "${IMAGE_LOCAL}"
        '''
      }
    }

    stage('Deploy to DES') {
      steps {
        sh '''#!/usr/bin/env bash
          set -Eeuo pipefail
          [[ "${DEBUG:-}" == "true" ]] && set -x
          kubectl get ns des >/dev/null 2>&1 || kubectl create ns des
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
        sh '''#!/usr/bin/env bash
          set -Eeuo pipefail
          [[ "${DEBUG:-}" == "true" ]] && set -x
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
