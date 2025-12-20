variable "environment" {
  description = "Deployment environment (dev/prod)"
}

variable "image_tag" {
  description = "Docker image tag"
}

variable "spring_profile" {
  description = "Spring profile to activate"
}

variable "frontend_url" {
  description = "Frontend URL (CORS)"
}

variable "vpc_id" {
  description = "VPC ID where ECS & ALB reside"
}

variable "public_subnets" {
  description = "List of public subnet IDs for ALB"
  type        = list(string)
}

variable "private_subnets" {
  description = "List of private subnet IDs for ECS tasks"
  type        = list(string)
}
