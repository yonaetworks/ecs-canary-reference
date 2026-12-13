provider "aws" {
  region = var.aws_region

  default_tags {
    tags = {
      Project   = "ecs-canary-reference"
      ManagedBy = "terraform"
      Phase     = "spike"
    }
  }
}

locals {
  name = "canary-lab-spike"

  # nginx answers its version on "/" and 200 on "/health". The version comes
  # from the VERSION environment variable, so a new revision only changes it.
  app_script = <<-SH
    cat > /etc/nginx/conf.d/default.conf <<CONF
    server {
      listen 80;
      default_type application/json;
      location = /health { return 200 "ok\n"; }
      location / { return 200 '{"version":"$VERSION"}\n'; }
    }
    CONF
    exec nginx -g 'daemon off;'
  SH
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
}

module "service" {
  source                      = "../../modules/canary-service"
  name                        = local.name
  vpc_id                      = module.network.vpc_id
  alb_subnet_ids              = module.network.public_subnet_ids
  alb_ingress_cidrs           = var.alb_ingress_cidrs
  cluster_arn                 = module.cluster.cluster_arn
  capacity_provider_name      = module.cluster.capacity_provider_name
  instance_sg_id              = module.cluster.instance_sg_id
  container_image             = "public.ecr.aws/nginx/nginx:stable-alpine"
  container_command           = ["sh", "-c", local.app_script]
  container_environment       = { VERSION = "v1" }
  deployment_mode             = "canary"
  canary_percent              = 50
  approval_timeout_in_minutes = var.approval_timeout_in_minutes
  dark_release                = { type = "header" }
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
