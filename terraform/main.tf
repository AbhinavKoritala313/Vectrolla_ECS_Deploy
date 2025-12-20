provider "aws" {
  region = "us-east-1"
}

############################
# EXISTING INFRA
############################

data "aws_ecs_cluster" "this" {
  cluster_name = "vectrolla-${var.environment}-cluster"
}

data "aws_ecs_service" "this" {
  cluster_arn  = data.aws_ecs_cluster.this.arn
  service_name = "vectrolla-service"
}

############################
# IAM (TASK ROLE)
############################

resource "aws_iam_role" "ecs_task_role" {
  name = "vectrolla-task-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Principal = { Service = "ecs-tasks.amazonaws.com" }
      Action = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy" "ssm_read" {
  role = aws_iam_role.ecs_task_role.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Action = [
        "ssm:GetParameter",
        "ssm:GetParameters"
      ]
      Resource = "arn:aws:ssm:*:*:parameter/vectrolla/${var.environment}/*"
    }]
  })
}

############################
# TASK DEFINITION
############################

resource "aws_ecs_task_definition" "this" {
  family                   = "vectrolla"
  requires_compatibilities = ["FARGATE"]
  network_mode             = "awsvpc"
  cpu                      = "512"
  memory                   = "1024"

  execution_role_arn = "arn:aws:iam::575030572075:role/ecsTaskExecutionRole"
  task_role_arn      = aws_iam_role.ecs_task_role.arn

  container_definitions = jsonencode([{
    name  = "vectrolla"
    image = "575030572075.dkr.ecr.us-east-1.amazonaws.com/vectrolla-repo:${var.image_tag}"

    portMappings = [{
      containerPort = 8080
    }]

    environment = [{
      name  = "SPRING_PROFILES_ACTIVE"
      value = var.spring_profile
    }]

    secrets = [
            { name = "SPRING_DATASOURCE_URL", valueFrom = "/vectrolla/${var.environment}/db/url" },
            { name = "SPRING_DATASOURCE_USERNAME", valueFrom = "/vectrolla/${var.environment}/db/username" },
            { name = "SPRING_DATASOURCE_PASSWORD", valueFrom = "/vectrolla/${var.environment}/db/password" },
            { name = "JWT_SECRET", valueFrom = "/vectrolla/${var.environment}/jwt/secret" },
            { name = "FRONTEND", valueFrom = "/vectrolla/${var.environment}/frontend/url" }
          ]
  }])
}

############################
# UPDATE EXISTING SERVICE
############################

resource "aws_ecs_service" "update" {
  name            = data.aws_ecs_service.this.service_name
  cluster         = data.aws_ecs_cluster.this.id
  task_definition = aws_ecs_task_definition.this.arn

  desired_count        = data.aws_ecs_service.this.desired_count
  force_new_deployment = true

  lifecycle {
    ignore_changes = [
      desired_count,
      network_configuration,
      load_balancer
    ]
  }
}
