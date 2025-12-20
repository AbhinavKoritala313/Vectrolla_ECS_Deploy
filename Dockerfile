FROM 575030572075.dkr.ecr.us-east-1.amazonaws.com/base-repo/base-img:latest

ARG JAR_FILE=target/*.jar

COPY ${JAR_FILE} app.jar

ENTRYPOINT ["java","-jar","/app.jar"]
