provider "aws" {
  region = var.aws_region

  default_tags {
    tags = {
      Project   = "ecs-canary-reference"
      ManagedBy = "terraform"
    }
  }
}

module "network" {
  source = "../../modules/network"
  name   = var.name
}

module "cluster" {
  source     = "../../modules/ecs-ec2-cluster"
  name       = var.name
  vpc_id     = module.network.vpc_id
  subnet_ids = module.network.public_subnet_ids
}

module "service" {
  source                 = "../../modules/canary-service"
  name                   = var.name
  vpc_id                 = module.network.vpc_id
  alb_subnet_ids         = module.network.public_subnet_ids
  alb_ingress_cidrs      = var.alb_ingress_cidrs
  cluster_arn            = module.cluster.cluster_arn
  capacity_provider_name = module.cluster.capacity_provider_name
  instance_sg_id         = module.cluster.instance_sg_id
  container_image        = var.initial_image
  deployment_mode        = var.deployment_mode
  canary_percent         = var.canary_percent
  dark_release           = var.dark_release
}

module "deployer" {
  source               = "../../modules/github-deployer"
  name                 = var.name
  github_repository    = var.github_repository
  create_oidc_provider = var.create_oidc_provider
  execution_role_arn   = module.service.execution_role_arn
  cluster_arn          = module.cluster.cluster_arn
  service_name         = module.service.service_name
}
