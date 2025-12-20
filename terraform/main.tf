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
  }])
}

############################
# SECURITY GROUPS
############################

resource "aws_security_group" "alb_sg" {
  name        = "alb-sg-${var.environment}"
  vpc_id      = var.vpc_id
  description = "Allow HTTP inbound"

  revoke_rules_on_delete = false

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

  lifecycle {
    prevent_destroy = true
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

  lifecycle {
    prevent_destroy = true
    ignore_changes  = all
  }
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

resource "null_resource" "deploy" {
  # triggers a redeploy whenever the task definition changes
  triggers = {
    task_definition = aws_ecs_task_definition.this.arn
  }

  provisioner "local-exec" {
    command =  "aws ecs update-service --cluster ${data.aws_ecs_cluster.this.cluster_name} --service ${data.aws_ecs_service.this.service_name} --task-definition ${aws_ecs_task_definition.this.arn} --force-new-deployment"

  }
}

