variable "aws_region" {
  description = "AWS region for the lab."
  type        = string
  default     = "us-east-1"
}

variable "github_repository" {
  description = "Repository whose workflows may deploy, as owner/name."
  type        = string
}

variable "github_subject_prefix" {
  description = "OIDC subject prefix for repositories that use GitHub immutable subjects (gh api repos/OWNER/NAME/actions/oidc/customization/sub). Null = repo:OWNER/NAME."
  type        = string
  default     = null
}

variable "application_subject_prefixes" {
  description = "OIDC subject prefixes of application repositories that deploy to the lab through the shared workflow."
  type        = list(string)
  default     = []
}

variable "create_oidc_provider" {
  description = "Create the GitHub OIDC provider (false if the account already has one)."
  type        = bool
  default     = true
}

variable "alb_ingress_cidrs" {
  description = "Addresses allowed to reach the load balancers. Single addresses only (/32), normally your own public IP."
  type        = list(string)

  validation {
    condition     = length(var.alb_ingress_cidrs) > 0 && alltrue([for c in var.alb_ingress_cidrs : can(cidrhost(c, 0)) && endswith(c, "/32")])
    error_message = "alb_ingress_cidrs must be single IPv4 addresses written as x.x.x.x/32."
  }
}

variable "budget_email" {
  description = "Email that receives the monthly budget alert."
  type        = string
}

variable "approval_timeout_in_minutes" {
  description = "Minutes a pause waits for a decision before rolling back by itself."
  type        = number
  default     = 60
}
