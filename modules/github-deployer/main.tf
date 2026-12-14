variable "name" {
  description = "Name prefix."
  type        = string
}

variable "github_repository" {
  description = "Repository allowed to deploy, as owner/name."
  type        = string

  validation {
    condition     = can(regex("^[A-Za-z0-9-]+/[A-Za-z0-9._-]+$", var.github_repository))
    error_message = "github_repository must look like owner/name."
  }
}

variable "github_subject_prefix" {
  description = <<-EOT
    Prefix of the OIDC subject GitHub sends for this repository. Leave null for the classic
    form repo:OWNER/NAME. Repositories that use GitHub's immutable subjects send
    repo:OWNER@OWNER_ID/NAME@REPO_ID; read it with
    gh api repos/OWNER/NAME/actions/oidc/customization/sub (field sub_claim_prefix).
  EOT
  type        = string
  default     = null

  validation {
    condition = var.github_subject_prefix == null || can(regex(
      "^repo:${split("/", var.github_repository)[0]}(@[0-9]+)?/${split("/", var.github_repository)[1]}(@[0-9]+)?$",
      var.github_subject_prefix,
    ))
    error_message = "github_subject_prefix must be repo:OWNER[@id]/NAME[@id] for github_repository."
  }
}

variable "application_subject_prefixes" {
  description = <<-EOT
    OIDC subject prefixes of application repositories that deploy through the shared
    workflow (repo:OWNER/NAME, or repo:OWNER@id/NAME@id with immutable subjects). Each is
    trusted on its main branch and on the same approval environments.
  EOT
  type        = list(string)
  default     = []

  validation {
    condition     = alltrue([for p in var.application_subject_prefixes : can(regex("^repo:[A-Za-z0-9_.-]+(@[0-9]+)?/[A-Za-z0-9_.-]+(@[0-9]+)?$", p))])
    error_message = "Each application subject prefix must name one repository: repo:OWNER[@id]/NAME[@id]."
  }
}

variable "ecr_repository_arns" {
  description = "ECR repositories the deploy role may push images to (empty = no image push)."
  type        = list(string)
  default     = []
}

variable "approval_environments" {
  description = "GitHub environments whose jobs release the deployment pauses."
  type        = list(string)
}

variable "create_oidc_provider" {
  description = "Create the GitHub OIDC provider (false if the account already has one)."
  type        = bool
  default     = true
}

variable "services" {
  description = "Services the pipeline deploys, keyed by service name, with their cluster and task execution role."
  type = map(object({
    cluster_arn        = string
    execution_role_arn = string
  }))
}

variable "tags" {
  description = "Tags for every resource."
  type        = map(string)
  default     = {}
}

locals {
  subject_prefix   = coalesce(var.github_subject_prefix, "repo:${var.github_repository}")
  trusted_prefixes = concat([local.subject_prefix], var.application_subject_prefixes)
  allowed_subjects = flatten([
    for p in local.trusted_prefixes : concat(
      ["${p}:ref:refs/heads/main"],
      [for e in var.approval_environments : "${p}:environment:${e}"],
    )
  ])
  account_id = data.aws_caller_identity.current.account_id
  service_deployment_arns = [
    for name, svc in var.services :
    "arn:aws:ecs:${split(":", svc.cluster_arn)[3]}:${local.account_id}:service-deployment/${element(split("/", svc.cluster_arn), 1)}/${name}/*"
  ]
  service_arns = [
    for name, svc in var.services :
    "arn:aws:ecs:${split(":", svc.cluster_arn)[3]}:${local.account_id}:service/${element(split("/", svc.cluster_arn), 1)}/${name}"
  ]
  execution_role_arns = [for svc in values(var.services) : svc.execution_role_arn]
  oidc_provider_arn   = var.create_oidc_provider ? aws_iam_openid_connect_provider.github[0].arn : data.aws_iam_openid_connect_provider.github[0].arn
}

data "aws_caller_identity" "current" {}

resource "aws_iam_openid_connect_provider" "github" {
  count          = var.create_oidc_provider ? 1 : 0
  url            = "https://token.actions.githubusercontent.com"
  client_id_list = ["sts.amazonaws.com"]
  tags           = var.tags
}

data "aws_iam_openid_connect_provider" "github" {
  count = var.create_oidc_provider ? 0 : 1
  url   = "https://token.actions.githubusercontent.com"
}

data "aws_iam_policy_document" "trust" {
  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]
    principals {
      type        = "Federated"
      identifiers = [local.oidc_provider_arn]
    }
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:aud"
      values   = ["sts.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:sub"
      values   = local.allowed_subjects
    }
  }
}

resource "aws_iam_role" "deploy" {
  name               = "${var.name}-github-deploy"
  assume_role_policy = data.aws_iam_policy_document.trust.json
  tags               = var.tags
}

data "aws_iam_policy_document" "deploy" {
  # Task definition and deployment-description APIs do not support
  # resource-level permissions.
  statement {
    sid = "EcsRead"
    actions = [
      "ecs:DescribeTaskDefinition",
      "ecs:RegisterTaskDefinition",
      "ecs:ListServiceDeployments",
      "ecs:DescribeServiceDeployments",
    ]
    resources = ["*"]
  }

  statement {
    sid       = "EcsDeploy"
    actions   = ["ecs:UpdateService", "ecs:DescribeServices"]
    resources = local.service_arns
  }

  statement {
    sid       = "EcsReleasePause"
    actions   = ["ecs:ContinueServiceDeployment"]
    resources = concat(local.service_arns, local.service_deployment_arns)
  }

  dynamic "statement" {
    for_each = length(var.ecr_repository_arns) > 0 ? [1] : []
    content {
      sid       = "EcrAuth"
      actions   = ["ecr:GetAuthorizationToken"]
      resources = ["*"]
    }
  }

  dynamic "statement" {
    for_each = length(var.ecr_repository_arns) > 0 ? [1] : []
    content {
      sid = "EcrPush"
      actions = [
        "ecr:BatchCheckLayerAvailability",
        "ecr:BatchGetImage",
        "ecr:CompleteLayerUpload",
        "ecr:DescribeImages",
        "ecr:GetDownloadUrlForLayer",
        "ecr:InitiateLayerUpload",
        "ecr:PutImage",
        "ecr:UploadLayerPart",
      ]
      resources = var.ecr_repository_arns
    }
  }

  statement {
    sid       = "PassExecutionRole"
    actions   = ["iam:PassRole"]
    resources = local.execution_role_arns
    condition {
      test     = "StringEquals"
      variable = "iam:PassedToService"
      values   = ["ecs-tasks.amazonaws.com"]
    }
  }
}

resource "aws_iam_role_policy" "deploy" {
  name   = "deploy"
  role   = aws_iam_role.deploy.id
  policy = data.aws_iam_policy_document.deploy.json
}

output "role_arn" {
  description = "Role the workflow assumes (repository variable AWS_ROLE_ARN)."
  value       = aws_iam_role.deploy.arn
}

output "approval_environments" {
  description = "GitHub environments trusted by the deploy role."
  value       = var.approval_environments
}

output "service_names" {
  description = "Services the deploy role may deploy."
  value       = keys(var.services)
}

output "allowed_subjects" {
  description = "OIDC subjects the deploy role trusts."
  value       = local.allowed_subjects
}
