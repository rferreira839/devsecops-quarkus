pipeline {
  agent any
  options { timestamps() }
  parameters {
    // Ambiente alvo do deploy (primeira opção = default)
    choice(name: 'TARGET_ENV',
          choices: ['des','prd'],
          description: 'Ambiente de destino (padrão: des)')

    // Gate opcional do Trivy
    choice(name: 'GATE_LEVEL',
          choices: ['none','critical','high+critical'],
          description: 'Nível que deve falhar o build se houver vulnerabilidades')

    // Promoção automática após DES (com aprovação manual)
    booleanParam(name: 'PROMOTE_TO_PRD',
                defaultValue: false,
                description: 'Após deploy em DES, promover automaticamente para PRD?')
  }

  environment {
    REGISTRY_PUSH = 'host.docker.internal:5112'     // push feito pelo Jenkins
    REGISTRY_PULL = 'k3d-registry.localhost:5000'   // como o cluster enxerga
    IMAGE         = 'quarkus-demo'
    TAG           = "0.1.${env.BUILD_NUMBER}"
    IMG_PUSH      = "${REGISTRY_PUSH}/${IMAGE}:${TAG}"
    IMG_PULL      = "${REGISTRY_PULL}/${IMAGE}:${TAG}"
    KCFG          = '/var/jenkins_home/.kube/config'
  }

  stages {
    stage('Checkout') {
      steps { checkout scm }
    }

    stage('Pre-check') {
      steps {
        sh '''
          set -eux
          test -f "$WORKSPACE/app/pom.xml"
          echo "pom.xml OK"
        '''
      }
    }

    stage('Build (Maven)') {
      steps {
        sh '''
          set -eux
          docker run --rm \
            --volumes-from jenkins \
            -w "$WORKSPACE/app" \
            maven:3.9-eclipse-temurin-17 \
            mvn -B -DskipTests=false clean package
        '''
      }
    }

    stage('Build & Push Docker Image') {
      steps {
        sh '''
          set -eux
          docker build -t ${IMG_PUSH} \
            -f "$WORKSPACE/docker/Dockerfile" \
            "$WORKSPACE"
          docker push ${IMG_PUSH}
        '''
      }
    }

    stage('Trivy Warmup (cache DB)') {
      steps {
        sh '''
          set -eux
          # baixa os DBs no volume persistente (usa o subcomando "image")
          docker run --rm -v trivy-cache:/root/.cache/ aquasec/trivy:latest image \
            --download-db-only --no-progress ${IMG_PUSH}
          docker run --rm -v trivy-cache:/root/.cache/ aquasec/trivy:latest image \
            --download-java-db-only --no-progress ${IMG_PUSH}
        '''
      }
    }

    stage('Scan Image (Trivy)') {
      options { timeout(time: 25, unit: 'MINUTES') }
      steps {
        sh '''
          set -eux

          # 1) Relatório sempre (não falha o build)
          docker run --rm \
            -v /var/run/docker.sock:/var/run/docker.sock \
            -v trivy-cache:/root/.cache/ \
            -e TRIVY_OFFLINE_SCAN=true \
            aquasec/trivy:latest image \
            --scanners vuln \
            --severity HIGH,CRITICAL \
            --timeout 20m \
            --exit-code 0 \
            --no-progress ${IMG_PUSH}

          # 2) Gate opcional (falha o build se achar findings no nível escolhido)
          case "${GATE_LEVEL:-none}" in
            "none")
              echo "Trivy Gate: desativado"
              ;;
            "critical")
              docker run --rm \
                -v /var/run/docker.sock:/var/run/docker.sock \
                -v trivy-cache:/root/.cache/ \
                -e TRIVY_OFFLINE_SCAN=true \
                aquasec/trivy:latest image \
                --scanners vuln \
                --severity CRITICAL \
                --timeout 20m \
                --exit-code 1 \
                --no-progress ${IMG_PUSH}
              ;;
            "high+critical")
              docker run --rm \
                -v /var/run/docker.sock:/var/run/docker.sock \
                -v trivy-cache:/root/.cache/ \
                -e TRIVY_OFFLINE_SCAN=true \
                aquasec/trivy:latest image \
                --scanners vuln \
                --severity HIGH,CRITICAL \
                --timeout 20m \
                --exit-code 1 \
                --no-progress ${IMG_PUSH}
              ;;
            *)
              echo "Valor inválido em GATE_LEVEL: ${GATE_LEVEL}"; exit 2
              ;;
          esac
        '''
      }
    }


    stage('Deploy') {
      steps {
        sh '''
          set -eux
          NS="${TARGET_ENV:-des}"
          WS="$WORKSPACE"

          # Garante que os manifests do ambiente existem (aplica se ainda não)
          docker run --rm --user 0 --volumes-from jenkins -e KUBECONFIG=${KCFG} \
            bitnami/kubectl:1.30 -n "$NS" get deploy/quarkus-demo \
            || docker run --rm --user 0 --volumes-from jenkins -e KUBECONFIG=${KCFG} \
                bitnami/kubectl:1.30 apply -k "$WS/k8s/overlays/$NS"

          # Descobre o nome do container (ex.: "quarkus")
          CONTAINER=$(docker run --rm --user 0 --volumes-from jenkins -e KUBECONFIG=${KCFG} \
            bitnami/kubectl:1.30 -n "$NS" get deploy/quarkus-demo \
            -o jsonpath='{.spec.template.spec.containers[0].name}')

          # Atualiza a imagem (referência que o CLUSTER enxerga) e aguarda o rollout
          docker run --rm --user 0 --volumes-from jenkins -e KUBECONFIG=${KCFG} \
            bitnami/kubectl:1.30 -n "$NS" set image deploy/quarkus-demo ${CONTAINER}=${IMG_PULL}

          docker run --rm --user 0 --volumes-from jenkins -e KUBECONFIG=${KCFG} \
            bitnami/kubectl:1.30 -n "$NS" rollout status deploy/quarkus-demo --timeout=180s
        '''
      }
    }
    stage('Aprovar promoção para PRD') {
      when { expression { return (params.PROMOTE_TO_PRD && (params.TARGET_ENV == 'des')) } }
      steps {
        script {
          timeout(time: 15, unit: 'MINUTES') {
            input message: "Promover ${env.IMG_PULL} para PRD?"
          }
        }
      }
    }

    stage('Deploy PRD (Promoção)') {
      when { expression { return (params.PROMOTE_TO_PRD && (params.TARGET_ENV == 'des')) } }
      steps {
        sh '''
          set -eux
          NS="prd"
          KCFG="${KCFG:-/var/jenkins_home/.kube/config}"
          WS="${WORKSPACE}"

          docker run --rm --user 0 --volumes-from jenkins -e KUBECONFIG=${KCFG} \
            bitnami/kubectl:1.30 -n "$NS" get deploy/quarkus-demo \
            || docker run --rm --user 0 --volumes-from jenkins -e KUBECONFIG=${KCFG} \
                bitnami/kubectl:1.30 apply -k "$WS/k8s/overlays/$NS"

          CONTAINER=$(docker run --rm --user 0 --volumes-from jenkins -e KUBECONFIG=${KCFG} \
            bitnami/kubectl:1.30 -n "$NS" get deploy/quarkus-demo \
            -o jsonpath='{.spec.template.spec.containers[0].name}')

          docker run --rm --user 0 --volumes-from jenkins -e KUBECONFIG=${KCFG} \
            bitnami/kubectl:1.30 -n "$NS" set image deploy/quarkus-demo ${CONTAINER}=${IMG_PULL}

          docker run --rm --user 0 --volumes-from jenkins -e KUBECONFIG=${KCFG} \
            bitnami/kubectl:1.30 -n "$NS" rollout status deploy/quarkus-demo --timeout=180s
        '''
      }
    }

  }

  post {
    success {
      script {
        def target = (params.TARGET_ENV ?: 'des').toUpperCase()
        echo "${target} atualizado com ${env.IMG_PULL}"
      }
    }
  }

}
