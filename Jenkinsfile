// Pipeline CI/CD - AppGestionDesProjets
// GIT -> Build -> Tests -> SonarQube -> Quality Gate -> Package -> Docker build/push -> Deploiement
//
// Prerequis Jenkins (voir GUIDE-JENKINS.md) :
//   - serveur SonarQube nomme "SonarQube" (Administrer Jenkins > System)
//   - credential "dockerhub-creds" (Username with password DockerHub)
//   - utilisateur jenkins dans le groupe docker
pipeline {
    agent any

    tools {
        jdk 'JDK21'   // Administrer Jenkins > Tools : JDK Temurin 21 installe automatiquement
    }

    parameters {
        string(name: 'GIT_URL',        defaultValue: 'https://github.com/AzizMchala/4IET-I1-AZIZMCHALA.git', description: 'Depot GitHub (format classe_nomEtudiant)')
        string(name: 'GIT_BRANCH',     defaultValue: 'main',            description: 'Branche')
        string(name: 'DOCKERHUB_USER', defaultValue: 'azizmch',         description: 'Compte DockerHub (minuscules)')
        string(name: 'IMAGE_PREFIX',   defaultValue: 'azizmchala-4iet-i1-appgestiondesprojets', description: 'Format nomprenom-classe-nomProjet (minuscules)')
        booleanParam(name: 'PUSH_DOCKERHUB', defaultValue: false,  description: 'Pousser les images sur DockerHub')
        booleanParam(name: 'DEPLOY_COMPOSE', defaultValue: true,  description: 'Deployer la stack avec docker compose')
        booleanParam(name: 'DEPLOY_K8S',     defaultValue: false, description: 'Deployer sur Minikube (kubectl)')
    }

    environment {
        TAG            = "${env.BUILD_NUMBER}"
        BACKEND_IMAGE  = "${params.DOCKERHUB_USER}/${params.IMAGE_PREFIX}-backend"
        FRONTEND_IMAGE = "${params.DOCKERHUB_USER}/${params.IMAGE_PREFIX}-frontend"
    }

    options {
        timestamps()
        buildDiscarder(logRotator(numToKeepStr: '10'))
    }

    stages {
        stage('GIT') {
            steps {
                git branch: params.GIT_BRANCH, url: params.GIT_URL
            }
        }

        stage('Build') {
            steps {
                dir('backend') {
                    sh 'chmod +x mvnw && ./mvnw -B clean compile'
                }
            }
        }

        stage('Tests') {
            steps {
                dir('backend') {
                    sh './mvnw -B test'
                }
            }
            post {
                always {
                    junit allowEmptyResults: true, testResults: 'backend/target/surefire-reports/*.xml'
                }
            }
        }

        stage('SonarQube') {
            steps {
                dir('backend') {
                    withSonarQubeEnv('SonarQube') {
                        sh './mvnw -B sonar:sonar -Dsonar.projectKey=devops-app-gestion-projets'
                    }
                }
            }
        }

        stage('Quality Gate') {
            steps {
                timeout(time: 5, unit: 'MINUTES') {
                    // SonarQube 26 refuse les webhooks vers une adresse locale :
                    // on attend la fin de l'analyse en interrogeant l'API, puis on lit le Quality Gate.
                    withSonarQubeEnv('SonarQube') {
                        sh '''
                            TASK_URL=$(grep ceTaskUrl backend/target/sonar/report-task.txt | cut -d= -f2-)
                            echo "Analyse SonarQube : $TASK_URL"
                            until curl -s -u "$SONAR_AUTH_TOKEN:" "$TASK_URL" | grep -qE '"status":"(SUCCESS|FAILED|CANCELED)"'; do
                                sleep 5
                            done
                        '''
                    }
                    waitForQualityGate abortPipeline: true
                }
            }
        }

        stage('Package') {
            steps {
                dir('backend') {
                    sh './mvnw -B package -DskipTests'
                }
                archiveArtifacts artifacts: 'backend/target/*.jar', fingerprint: true
            }
        }

        stage('Docker Build') {
            steps {
                sh 'docker build -t $BACKEND_IMAGE:$TAG -t $BACKEND_IMAGE:latest backend'
                sh 'docker build -t $FRONTEND_IMAGE:$TAG -t $FRONTEND_IMAGE:latest frontend'
            }
        }

        stage('Docker Push') {
            when { expression { params.PUSH_DOCKERHUB } }
            steps {
                withCredentials([usernamePassword(credentialsId: 'dockerhub-creds',
                                                  usernameVariable: 'DH_USER',
                                                  passwordVariable: 'DH_PASS')]) {
                    sh '''
                        echo "$DH_PASS" | docker login -u "$DH_USER" --password-stdin
                        docker push $BACKEND_IMAGE:$TAG
                        docker push $BACKEND_IMAGE:latest
                        docker push $FRONTEND_IMAGE:$TAG
                        docker push $FRONTEND_IMAGE:latest
                        docker logout
                    '''
                }
            }
        }

        stage('Deploy Docker Compose') {
            when { expression { params.DEPLOY_COMPOSE } }
            steps {
                sh '''
                    docker compose -p devops-appgestiondesprojets up -d --no-build
                    docker compose -p devops-appgestiondesprojets ps
                '''
            }
        }

        stage('Deploy Kubernetes') {
            when { expression { params.DEPLOY_K8S } }
            steps {
                sh '''
                    kubectl get namespace devops || kubectl create namespace devops
                    kubectl apply -f k8s/mysql-deployment.yaml
                    sed -e "s#DOCKERHUB_USER/BACKEND_REPO:TAG#$BACKEND_IMAGE:$TAG#" k8s/spring-deployment.yaml | kubectl apply -f -
                    sed -e "s#DOCKERHUB_USER/FRONTEND_REPO:TAG#$FRONTEND_IMAGE:$TAG#" k8s/frontend-deployment.yaml | kubectl apply -f -
                    kubectl get pods,svc -n devops
                '''
            }
        }
    }

    post {
        success { echo "Pipeline OK - images ${BACKEND_IMAGE}:${TAG} et ${FRONTEND_IMAGE}:${TAG}" }
        failure { echo 'Pipeline en echec : voir les logs du stage rouge' }
    }
}
