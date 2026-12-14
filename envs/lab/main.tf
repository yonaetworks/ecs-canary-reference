provider "aws" {
  region = var.aws_region

  default_tags {
    tags = {
      Project   = "ecs-canary-reference"
      ManagedBy = "terraform"
      Phase     = "lab"
    }
  }
}

locals {
  name = "canary-lab"

  # nginx answers {"version": VERSION} on "/" and 200 on "/health". With
  # BROKEN=true, "/" answers 500 while "/health" stays 200, so the revision
  # looks healthy to the load balancer and only a reviewer catches it.
  app_script = <<-SH
    if [ "$BROKEN" = "true" ]; then CODE=500; else CODE=200; fi
    cat > /etc/nginx/conf.d/default.conf <<CONF
    server {
      listen 80;
      default_type application/json;
      location = /health { return 200 "ok\n"; }
      location / { return $CODE '{"version":"$VERSION"}\n'; }
    }
    CONF
    exec nginx -g 'daemon off;'
  SH

  service_defaults = {
    container_image       = "public.ecr.aws/nginx/nginx:stable-alpine"
    container_command     = ["sh", "-c", local.app_script]
    container_environment = { VERSION = "v1", BROKEN = "false" }
  }
}

module "network" {
  source = "../../modules/network"
  name   = local.name
}

module "cluster" {
  source     = "../../modules/ecs-ec2-cluster"
  name       = local.name
  vpc_id     = module.network.vpc_id
  subnet_ids = module.network.public_subnet_ids
  max_size   = 3
}

module "nonprod" {
  source                      = "../../modules/canary-service"
  name                        = "${local.name}-nonprod"
  vpc_id                      = module.network.vpc_id
  alb_subnet_ids              = module.network.public_subnet_ids
  alb_ingress_cidrs           = var.alb_ingress_cidrs
  cluster_arn                 = module.cluster.cluster_arn
  capacity_provider_name      = module.cluster.capacity_provider_name
  instance_sg_id              = module.cluster.instance_sg_id
  container_image             = local.service_defaults.container_image
  container_command           = local.service_defaults.container_command
  container_environment       = local.service_defaults.container_environment
  deployment_mode             = "blue_green"
  approval_timeout_in_minutes = var.approval_timeout_in_minutes
  dark_release                = { type = "host", host = "dark.nonprod.lab.test" }
}

module "prod" {
  source                      = "../../modules/canary-service"
  name                        = "${local.name}-prod"
  vpc_id                      = module.network.vpc_id
  alb_subnet_ids              = module.network.public_subnet_ids
  alb_ingress_cidrs           = var.alb_ingress_cidrs
  cluster_arn                 = module.cluster.cluster_arn
  capacity_provider_name      = module.cluster.capacity_provider_name
  instance_sg_id              = module.cluster.instance_sg_id
  container_image             = local.service_defaults.container_image
  container_command           = local.service_defaults.container_command
  container_environment       = local.service_defaults.container_environment
  deployment_mode             = "canary"
  canary_percent              = 50
  approval_timeout_in_minutes = var.approval_timeout_in_minutes
  dark_release                = { type = "header" }
}

module "deployer" {
  source                       = "../../modules/github-deployer"
  name                         = local.name
  github_repository            = var.github_repository
  github_subject_prefix        = var.github_subject_prefix
  application_subject_prefixes = var.application_subject_prefixes
  ecr_repository_arns          = [aws_ecr_repository.app.arn]
  create_oidc_provider         = var.create_oidc_provider
  approval_environments = [
    "lab-nonprod-dark-review",
    "lab-prod-dark-review",
    "lab-prod-full-rollout",
  ]
  services = {
    (module.nonprod.service_name) = { cluster_arn = module.cluster.cluster_arn, execution_role_arn = module.nonprod.execution_role_arn }
    (module.prod.service_name)    = { cluster_arn = module.cluster.cluster_arn, execution_role_arn = module.prod.execution_role_arn }
  }
}

# Images of the application repository (built and pushed by its pipeline).
resource "aws_ecr_repository" "app" {
  name                 = "canary-demo-app"
  image_tag_mutability = "IMMUTABLE"
  force_delete         = true

  image_scanning_configuration {
    scan_on_push = true
  }
}

resource "aws_ecr_lifecycle_policy" "app" {
  repository = aws_ecr_repository.app.name
  policy = jsonencode({
    rules = [{
      rulePriority = 1
      description  = "Keep the last 20 images"
      selection    = { tagStatus = "any", countType = "imageCountMoreThan", countNumber = 20 }
      action       = { type = "expire" }
    }]
  })
}

resource "aws_budgets_budget" "monthly" {
  name         = "${local.name}-monthly"
  budget_type  = "COST"
  limit_amount = "10"
  limit_unit   = "USD"
  time_unit    = "MONTHLY"

  notification {
    comparison_operator        = "GREATER_THAN"
    threshold                  = 80
    threshold_type             = "PERCENTAGE"
    notification_type          = "ACTUAL"
    subscriber_email_addresses = [var.budget_email]
  }
}
