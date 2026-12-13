variable "aws_region" {
  description = "Region of the lab."
  type        = string
  default     = "us-east-1"
}

variable "name" {
  description = "Name prefix of every resource."
  type        = string
  default     = "canary-lab"
}

variable "github_repository" {
  description = "owner/name of the repository whose workflows deploy."
  type        = string
}

variable "create_oidc_provider" {
  description = "Set to false if the account already has the GitHub OIDC provider."
  type        = bool
  default     = true
}

variable "alb_ingress_cidrs" {
  description = "Who can reach the load balancer. Use your own IP (x.x.x.x/32)."
  type        = list(string)
}

variable "initial_image" {
  description = "Image of the first revision, pushed by scripts/push-initial-image.sh."
  type        = string
}

variable "deployment_mode" {
  description = "canary (0 -> 50 -> 100) or blue_green (0 -> 100)."
  type        = string
  default     = "canary"
}

variable "canary_percent" {
  description = "Traffic share of the canary step."
  type        = number
  default     = 50
}

variable "dark_release" {
  description = "Dark route: by header (default) or by host."
  type = object({
    type         = string
    header_name  = optional(string, "Dark-Release")
    header_value = optional(string, "true")
    host         = optional(string)
  })
  default = { type = "header" }
}
