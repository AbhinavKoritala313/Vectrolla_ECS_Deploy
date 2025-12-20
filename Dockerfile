# Use your base image
FROM 575030572075.dkr.ecr.us-east-1.amazonaws.com/base-repo/base-img:1.0

# Set the working directory inside the container
WORKDIR /app

# Argument to specify the JAR file during build
ARG JAR_FILE=target/*.jar

# Copy the JAR file into the container as app.jar
COPY ${JAR_FILE} app.jar

# Expose the port your Spring Boot app listens on
EXPOSE 8080

# Entry point to run the app
ENTRYPOINT ["java", "-jar", "app.jar"]
