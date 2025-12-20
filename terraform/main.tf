provider "aws" {
  region = "us-east-1"
}

############################
# VARIABLES
############################
variable "vpc_id" {}
variable "public_subnets" { type = list(string) }
variable "private_subnets" { type = list(string) }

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
      Effect    = "Allow"
      Principal = { Service = "ecs-tasks.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy" "ssm_read" {
  role = aws_iam_role.ecs_task_role.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = [
        "ssm:GetParameter",
        "ssm:GetParameters",
      ]
      Resource = "arn:aws:ssm:*:*:parameter/vectrolla/${var.environment}/*"
    }]
  })
}

############################
# ECS TASK DEFINITION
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
    },
{
    name  = "FRONTEND"
    value = var.frontend_url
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
# SECURITY GROUPS
############################

resource "aws_security_group" "alb_sg" {
  name        = "alb-sg-${var.environment}"
  vpc_id      = var.vpc_id
  description = "Allow HTTP inbound"

  ingress {
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

resource "aws_security_group" "ecs_sg" {
  name        = "ecs-sg-${var.environment}"
  vpc_id      = var.vpc_id
  description = "Allow traffic from ALB"

  ingress {
    from_port       = 8080
    to_port         = 8080
    protocol        = "tcp"
    security_groups = [aws_security_group.alb_sg.id]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

############################
# ALB + TARGET GROUP
############################

resource "aws_lb" "this" {
  name               = "vectrolla-alb-${var.environment}"
  internal           = false
  load_balancer_type = "application"
  security_groups    = [aws_security_group.alb_sg.id]
  subnets            = var.public_subnets
}

resource "aws_lb_target_group" "ecs_tg" {
  name        = "vectrolla-tg-${var.environment}"
  port        = 8080
  protocol    = "HTTP"
  vpc_id      = var.vpc_id
  target_type = "ip"
}

resource "aws_lb_listener" "http" {
  load_balancer_arn = aws_lb.this.arn
  port              = 80
  protocol          = "HTTP"

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.ecs_tg.arn
  }
}

############################
# ECS SERVICE
############################

resource "aws_ecs_service" "update" {
  name            = data.aws_ecs_service.this.service_name
  cluster         = data.aws_ecs_cluster.this.id
  task_definition = aws_ecs_task_definition.this.arn
  desired_count   = data.aws_ecs_service.this.desired_count
  launch_type     = "FARGATE"
  force_new_deployment = true

  network_configuration {
    subnets          = var.private_subnets
    security_groups  = [aws_security_group.ecs_sg.id]
    assign_public_ip = false
  }

  load_balancer {
    target_group_arn = aws_lb_target_group.ecs_tg.arn
    container_name   = "vectrolla"
    container_port   = 8080
  }

  lifecycle {
    ignore_changes = [
      desired_count,
      network_configuration,
      load_balancer
    ]
  }
}
