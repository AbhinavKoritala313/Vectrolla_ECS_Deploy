pipeline {
    agent any

    parameters {
        booleanParam(
            name: 'QA_FLAG',
            defaultValue: false,
            description: 'Run QA stages after DEV deployment'
        )
    }

    environment {
        AWS_REGION = 'us-east-1'
        APP_NAME   = 'vectrolla-service'

        BRANCH  = "${env.BRANCH_NAME}"
        IS_PROD = "${env.BRANCH_NAME == 'main'}"
        ENV     = "${env.BRANCH_NAME == 'main' ? 'prod' : 'dev'}"

        CLUSTER_NAME = "vectrolla-${ENV}-cluster"
   // dynamically pick dev/prod cluster
        ECR_REPO = '575030572075.dkr.ecr.us-east-1.amazonaws.com/vectrolla-repo'
    }



    stages {

        /* ================= ANALYTICS ================= */

        stage('Start Analytics Tracker') {
            steps {
                echo "Build started | branch=${BRANCH} | env=${ENV} | qa=${params.QA_FLAG}"
            }
        }

        /* ================= PRECHECK ================= */

        stage('Pre-check Validation') {
            steps {
                echo "Validating Jenkins access to GitHub, Artifactory, AWS"
                bat 'where mvn'
                bat 'where docker'
                bat 'where terraform'
            }
        }

        /* ================= CHECKOUT ================= */

        stage('Checkout') {
            steps {
                git branch: "${BRANCH}", url: 'https://github.com/AbhinavKoritala313/Vectrolla_ECS_Deploy',
                credentialsId: 'git-PAT'
            }
        }

        /* ================= BUILD ================= */

        stage('Build & Unit Tests') {
            steps {
                bat 'mvn clean verify -DskipITs=true'
            }
        }

        /* ================= ARTIFACT VERSION ================= */

        stage('Extract Version') {
            steps {
                script {
                    def output = bat(
                        script: 'mvn help:evaluate -Dexpression=project.version -q -DforceStdout',
                        returnStdout: true
                    ).trim().split('\r?\n')

                    env.APP_VERSION = output[-1]
                    env.IMAGE_TAG = "${ENV}-${env.APP_VERSION}-${BUILD_NUMBER}"

                    echo "Version=${env.APP_VERSION}"
                    echo "ImageTag=${env.IMAGE_TAG}"
                }
            }
        }

        /* ================= SONAR ================= */

        stage('SonarQube Analysis') {
            steps {
                withCredentials([string(credentialsId: 'sonarqube-token', variable: 'SONAR_TOKEN')]) {
                    withSonarQubeEnv('VectrollaSonar') {
                        bat """
                        mvn sonar:sonar ^
                          -Dsonar.projectKey=svectrolla-ecs-analysis ^
                          -Dsonar.login=%SONAR_TOKEN%
                        """
                    }
                }
            }
        }

        /* ================= DOCKER ================= */

        stage('Docker Build & Push') {
            steps {
                withAWS(credentials: 'aws-eb-creds', region: "${AWS_REGION}") {
                    bat """
                    aws ecr get-login-password --region %AWS_REGION% ^
                      | docker login --username AWS --password-stdin %ECR_REPO%

                    docker build -t %ECR_REPO%:%IMAGE_TAG% .
                    docker push %ECR_REPO%:%IMAGE_TAG%
                    """
                }
            }
        }

        /* ================= IAM CHECK ================= */

        stage('IAM Role Validation') {
            steps {
                withAWS(credentials: 'aws-eb-creds', region: "${AWS_REGION}") {
                    bat 'aws iam get-role --role-name ecsTaskExecutionRole'
                }
            }
        }

        /* ================= PREDEPLOY ================= */

        stage('Pre-deploy Checks') {
            steps {
                withAWS(credentials: 'aws-eb-creds', region: "${AWS_REGION}") {
                    bat """
                    aws ecs describe-clusters --clusters %CLUSTER_NAME%
                    aws ecs describe-services --cluster %CLUSTER_NAME% --services %APP_NAME%
                    """
                }
            }
        }

        /* ================= DEPLOY LOCK ================= */

        stage('Deployment Lock') {
            steps {
                lock(resource: "ecs-${ENV}") {
                    echo "Lock acquired for ${ENV}"
                }
            }
        }

        /* ================= DEPLOY ================= */

        stage('Deploy to ECS') {
            steps {
                withAWS(credentials: 'aws-eb-creds', region: "${AWS_REGION}") {
                    dir('terraform') {
                        bat """
                        terraform init
                        terraform apply -auto-approve ^
                          -var-file=${ENV}.tfvars ^
                          -var="image_tag=${IMAGE_TAG}" ^
                          -var="spring_profile=${ENV}"
                        """
                    }
                }
            }
        }



        /* ================= QA EXTENSION ================= */

        stage('QA – Tests') {
            when {
                allOf {
                    expression { !IS_PROD }
                    expression { params.QA_FLAG }
                }
            }
            steps {
                bat 'mvn verify -Pqa'
            }
        }
    }

    post {
        success {
            echo "✅ SUCCESS | env=${ENV} | image=${IMAGE_TAG}"
        }
        failure {
            echo "❌ FAILED | env=${ENV}"
        }
    }
}
