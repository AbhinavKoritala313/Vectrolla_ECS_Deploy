provider "aws" {
  region = "us-east-1"
}

############################
# ACM CERTIFICATE
############################
data "aws_acm_certificate" "api_cert" {
  domain      = "ecs-api.vectrolla.abrdns.com"
  statuses    = ["ISSUED"]
  most_recent = true
}

############################
# EXISTING INFRA
############################
data "aws_ecs_cluster" "this" {
  cluster_name = "vectrolla-${var.environment}-cluster"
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
        "ssm:GetParameters"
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

  lifecycle {
    create_before_destroy = true
  }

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

    logConfiguration = {
      logDriver = "awslogs"
      options = {
        "awslogs-group"         = "/ecs/vectrolla-${var.environment}"
        "awslogs-region"        = "us-east-1"
        "awslogs-stream-prefix" = "ecs"
      }
    }
  }])
}

############################
# SECURITY GROUPS
############################
resource "aws_security_group" "alb_sg" {
  name        = "alb-sg-${var.environment}"
  description = "ALB security group"
  vpc_id      = var.vpc_id

  lifecycle {
    prevent_destroy = true
    ignore_changes  = [description, tags]
  }

  ingress {
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  ingress {
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name        = "alb-sg-${var.environment}"
    Component   = "alb"
    Environment = var.environment
    ManagedBy   = "terraform"
    Purpose     = "Public ALB HTTPS ingress"
  }
}

resource "aws_security_group" "ecs_sg" {
  name        = "ecs-sg-${var.environment}"
  vpc_id      = var.vpc_id
  description = "Allow traffic from ALB"

  revoke_rules_on_delete = false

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
  deregistration_delay = 30

  health_check {
    path                = "/actuator/health"
    matcher             = "200"
    interval            = 30
    timeout             = 5
    healthy_threshold   = 2
    unhealthy_threshold = 2
  }
}

resource "aws_lb_listener" "https" {
  load_balancer_arn = aws_lb.this.arn
  port              = 443
  protocol          = "HTTPS"
  certificate_arn   = data.aws_acm_certificate.api_cert.arn

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.ecs_tg.arn
  }
}

resource "aws_lb_listener" "http" {
  load_balancer_arn = aws_lb.this.arn
  port              = 80
  protocol          = "HTTP"

  default_action {
    type = "redirect"

    redirect {
      port        = "443"
      protocol    = "HTTPS"
      status_code = "HTTP_301"
    }
  }
}

############################
# ECS SERVICE
############################
resource "aws_ecs_service" "vectrolla" {
  name            = "vectrolla-service"
  cluster         = data.aws_ecs_cluster.this.id
  task_definition = aws_ecs_task_definition.this.arn
  desired_count   = 1
  launch_type     = "FARGATE"

  network_configuration {
    subnets          = var.public_subnets
    security_groups  = [aws_security_group.ecs_sg.id]
    assign_public_ip = true
  }

  load_balancer {
    target_group_arn = aws_lb_target_group.ecs_tg.arn
    container_name   = "vectrolla"
    container_port   = 8080
  }
  capacity_provider_strategy {
      capacity_provider = "FARGATE_SPOT"
      weight            = 1
    }

  force_new_deployment = true   # <<<< Add this line

  tags = {
      Environment = var.environment
    }
  depends_on = [aws_lb_listener.https]
}
