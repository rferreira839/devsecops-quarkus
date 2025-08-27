pipeline {
  agent any
  options { timestamps() }
  environment {
    IMAGE_FULL = 'k3d-reglocal:5112/quarkus-demo:0.1.0'
    KCFG       = '/var/jenkins_home/.kube/config'
  }
  stages {
    stage('Checkout') {
      steps { checkout scm }
    }
    stage('Deploy DES') {
      steps {
        sh '''
          set -eux

          # Descobre o nome do container do Deployment (ex.: "quarkus")
          CONTAINER=$(docker run --rm --user 0 --volumes-from jenkins \
            -e KUBECONFIG=${KCFG} \
            bitnami/kubectl:1.30 -n des get deploy/quarkus-demo \
            -o jsonpath='{.spec.template.spec.containers[0].name}')

          # Se não existir o deploy ainda, aplica os manifests
          docker run --rm --user 0 --volumes-from jenkins -e KUBECONFIG=${KCFG} \
            bitnami/kubectl:1.30 -n des get deploy/quarkus-demo \
            || docker run --rm --user 0 --volumes-from jenkins -e KUBECONFIG=${KCFG} \
                bitnami/kubectl:1.30 apply -k k8s/overlays/des

          # Atualiza a imagem usando o nome do container detectado
          docker run --rm --user 0 --volumes-from jenkins -e KUBECONFIG=${KCFG} \
            bitnami/kubectl:1.30 -n des set image deploy/quarkus-demo ${CONTAINER}=${IMAGE_FULL}

          # Aguarda rollout
          docker run --rm --user 0 --volumes-from jenkins -e KUBECONFIG=${KCFG} \
            bitnami/kubectl:1.30 -n des rollout status deploy/quarkus-demo --timeout=120s
        '''
      }
    }

  }
  post {
    success { echo 'DES atualizado com sucesso.' }
  }
}
