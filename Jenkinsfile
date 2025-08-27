pipeline {
  agent any
  options { timestamps() }

  environment {
    REGISTRY_PUSH = 'host.docker.internal:5112'     // push feito pelo Jenkins
    REGISTRY_PULL = 'k3d-registry.localhost:5000'   // como o cluster puxa
    IMAGE    = 'quarkus-demo'
    TAG      = "0.1.${env.BUILD_NUMBER}"
    IMG_PUSH = "${REGISTRY_PUSH}/${IMAGE}:${TAG}"
    IMG_PULL = "${REGISTRY_PULL}/${IMAGE}:${TAG}"
    KCFG     = '/var/jenkins_home/.kube/config'
  }

  stages {
    stage('Checkout') {
      steps { checkout scm }
    }

    stage('Pre-check') {
      steps {
        sh '''
          set -eux
          test -f app/pom.xml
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
            -w /var/jenkins_home/workspace/devsecops-quarkus/app \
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
            -f /var/jenkins_home/workspace/devsecops-quarkus/docker/Dockerfile \
              /var/jenkins_home/workspace/devsecops-quarkus
          docker push ${IMG_PUSH}
        '''
      }
    }

    stage('Scan Image (Trivy)') {
      steps {
        sh '''
          set -eux
          docker run --rm \
            -v /var/run/docker.sock:/var/run/docker.sock \
            aquasec/trivy:latest image \
            --severity HIGH,CRITICAL \
            --exit-code 0 \
            --no-progress ${IMG_PUSH}
        '''
      }
    }

    stage('Deploy DES') {
      steps {
        sh '''
          set -eux

          # Caminho absoluto do repo dentro do container do Jenkins
          WS="/var/jenkins_home/workspace/devsecops-quarkus"

          # Garante que o Deployment existe (se não, aplica os manifests do DES)
          docker run --rm --user 0 --volumes-from jenkins -e KUBECONFIG=${KCFG} \
            bitnami/kubectl:1.30 -n des get deploy/quarkus-demo \
            || docker run --rm --user 0 --volumes-from jenkins -e KUBECONFIG=${KCFG} \
                bitnami/kubectl:1.30 apply -k "$WS/k8s/overlays/des"

          # Descobre o nome do container do Deployment (ex.: "quarkus")
          CONTAINER=$(docker run --rm --user 0 --volumes-from jenkins \
            -e KUBECONFIG=${KCFG} \
            bitnami/kubectl:1.30 -n des get deploy/quarkus-demo \
            -o jsonpath='{.spec.template.spec.containers[0].name}')

          # Atualiza a imagem usando a referência que o CLUSTER enxerga (IMG_PULL)
          docker run --rm --user 0 --volumes-from jenkins -e KUBECONFIG=${KCFG} \
            bitnami/kubectl:1.30 -n des set image deploy/quarkus-demo ${CONTAINER}=${IMG_PULL}

          # Aguarda o rollout
          docker run --rm --user 0 --volumes-from jenkins -e KUBECONFIG=${KCFG} \
            bitnami/kubectl:1.30 -n des rollout status deploy/quarkus-demo --timeout=180s
        '''
      }
    }

  post {
    success {
      echo "DES atualizado com ${IMAGE_FULL}"
      echo "Para acessar: com port-forward -> curl -H 'Host: localhost' http://127.0.0.1:18080/hello"
    }
  }
}
