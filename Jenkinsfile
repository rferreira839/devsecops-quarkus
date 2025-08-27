pipeline {
  agent any
  options { timestamps() }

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
      options { timeout(time: 25, unit: 'MINUTES') } // margem confortável
      steps {
        sh '''
          set -eux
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
        '''
      }
    }

    stage('Deploy DES') {
      steps {
        sh '''
          set -eux
          WS="$WORKSPACE"

          # Garante manifests aplicados se faltar o deploy
          docker run --rm --user 0 --volumes-from jenkins -e KUBECONFIG=${KCFG} \
            bitnami/kubectl:1.30 -n des get deploy/quarkus-demo \
            || docker run --rm --user 0 --volumes-from jenkins -e KUBECONFIG=${KCFG} \
                 bitnami/kubectl:1.30 apply -k "$WS/k8s/overlays/des"

          # Descobre o nome do container (ex.: "quarkus")
          CONTAINER=$(docker run --rm --user 0 --volumes-from jenkins -e KUBECONFIG=${KCFG} \
            bitnami/kubectl:1.30 -n des get deploy/quarkus-demo \
            -o jsonpath='{.spec.template.spec.containers[0].name}')

          # Atualiza a imagem (referência que o cluster enxerga) e aguarda rollout
          docker run --rm --user 0 --volumes-from jenkins -e KUBECONFIG=${KCFG} \
            bitnami/kubectl:1.30 -n des set image deploy/quarkus-demo ${CONTAINER}=${IMG_PULL}

          docker run --rm --user 0 --volumes-from jenkins -e KUBECONFIG=${KCFG} \
            bitnami/kubectl:1.30 -n des rollout status deploy/quarkus-demo --timeout=180s
        '''
      }
    }
  }

  post {
    success {
      echo "DES atualizado com ${IMG_PULL}"
    }
  }
}
