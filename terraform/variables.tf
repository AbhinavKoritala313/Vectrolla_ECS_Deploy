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
