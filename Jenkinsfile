pipeline {
  agent any
  options { timestamps() }

  environment {
    REGISTRY_PUSH = 'host.docker.internal:5112'     // acessível do Jenkins
    REGISTRY_PULL = 'k3d-registry.localhost:5000'   // acessível dentro do cluster k3d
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
          docker tag ${IMG_PUSH} ${IMG_PULL}
          docker push ${IMG_PUSH}
          docker push ${IMG_PULL}
        '''
      }
    }

    stage('Scan Image (Trivy)') {
      steps {
        sh '''
          set -eux
          docker run --rm aquasec/trivy:latest image \
            --severity HIGH,CRITICAL \
            --exit-code 0 \
            --no-progress ${IMAGE_FULL}
        '''
      }
    }

    stage('Deploy DES') {
      steps {
        sh '''
          set -eux

          # Garante manifests aplicados (se necessário)
          docker run --rm --user 0 --volumes-from jenkins -e KUBECONFIG=${KCFG} \
            bitnami/kubectl:1.30 -n des get deploy/quarkus-demo \
            || docker run --rm --user 0 --volumes-from jenkins -e KUBECONFIG=${KCFG} \
                 bitnami/kubectl:1.30 apply -k k8s/overlays/des

          # Descobre o nome do container do Deployment (ex.: "quarkus")
          CONTAINER=$(docker run --rm --user 0 --volumes-from jenkins \
            -e KUBECONFIG=${KCFG} \
            bitnami/kubectl:1.30 -n des get deploy/quarkus-demo \
            -o jsonpath='{.spec.template.spec.containers[0].name}')

          # Atualiza a imagem e aguarda o rollout
          docker run --rm --user 0 --volumes-from jenkins -e KUBECONFIG=${KCFG} \
            bitnami/kubectl:1.30 -n des set image deploy/quarkus-demo ${CONTAINER}=${IMAGE_FULL}

          docker run --rm --user 0 --volumes-from jenkins -e KUBECONFIG=${KCFG} \
            bitnami/kubectl:1.30 -n des rollout status deploy/quarkus-demo --timeout=180s
        '''
      }
    }
  }

  post {
    success {
      echo "DES atualizado com ${IMAGE_FULL}"
      echo "Para acessar: com port-forward -> curl -H 'Host: localhost' http://127.0.0.1:18080/hello"
    }
  }
}
