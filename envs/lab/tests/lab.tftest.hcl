mock_provider "aws" {
  mock_data "aws_region" {
    defaults = { region = "us-east-1", name = "us-east-1" }
  }
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}" }
  }
  mock_data "aws_availability_zones" {
    defaults = { names = ["us-east-1a", "us-east-1b"] }
  }
  mock_data "aws_ssm_parameter" {
    defaults = { value = "ami-0123456789abcdef0" }
  }
  mock_data "aws_caller_identity" {
    defaults = { account_id = "111122223333" }
  }
}

variables {
  github_repository = "octo-user/ecs-canary-reference"
  alb_ingress_cidrs = ["203.0.113.10/32"]
  budget_email      = "owner@example.com"
  # Keep tests independent of a local terraform.tfvars.
  aws_region                   = "us-east-1"
  github_subject_prefix        = null
  application_subject_prefixes = []
}

run "prod_is_a_fifty_percent_canary_with_a_header_dark_route" {
  command = plan

  assert {
    condition     = module.prod.service_name == "canary-lab-prod" && module.prod.deployment_strategy == "CANARY" && module.prod.canary_percent == 50
    error_message = "prod must be canary-lab-prod with CANARY at 50%"
  }
  assert {
    condition     = module.prod.dark_release.type == "header" && module.prod.dark_release.header_name == "Dark-Release"
    error_message = "prod's dark route is the Dark-Release header"
  }
  assert {
    condition     = module.prod.approval_timeout_in_minutes == 60
    error_message = "a pause waits 60 minutes before rolling back"
  }
}

run "nonprod_is_blue_green_with_a_host_dark_route" {
  command = plan

  assert {
    condition     = module.nonprod.service_name == "canary-lab-nonprod" && module.nonprod.deployment_strategy == "BLUE_GREEN"
    error_message = "nonprod must be canary-lab-nonprod with BLUE_GREEN"
  }
  assert {
    condition     = module.nonprod.dark_release.type == "host" && module.nonprod.dark_release.host == "dark.nonprod.lab.test"
    error_message = "nonprod's dark route is the host dark.nonprod.lab.test"
  }
}

run "both_services_start_at_v1_and_can_be_broken" {
  command = plan

  assert {
    condition     = strcontains(join(" ", module.prod.container_command), "$BROKEN") && strcontains(join(" ", module.prod.container_command), "return $CODE")
    error_message = "the app must answer 500 on / when BROKEN is true"
  }
}

run "deployer_trusts_exactly_three_environments_and_two_services" {
  command = plan

  assert {
    condition = toset(module.deployer.approval_environments) == toset([
      "lab-nonprod-dark-review", "lab-prod-dark-review", "lab-prod-full-rollout",
    ])
    error_message = "the deploy role trusts the three approval environments"
  }
  assert {
    condition     = toset(module.deployer.service_names) == toset(["canary-lab-nonprod", "canary-lab-prod"])
    error_message = "the deploy role may deploy only the two lab services"
  }
}

run "github_variables_name_every_environment" {
  command = plan

  assert {
    condition     = output.github_variables["LAB_PROD_DEPLOYMENT_MODE"] == "canary" && output.github_variables["LAB_NONPROD_DEPLOYMENT_MODE"] == "blue_green"
    error_message = "each environment's mode is a repository variable"
  }
  assert {
    condition     = output.github_variables["LAB_PROD_ECS_SERVICE"] == "canary-lab-prod" && output.github_variables["LAB_NONPROD_ECS_SERVICE"] == "canary-lab-nonprod"
    error_message = "each environment's service is a repository variable"
  }
}

run "budget_and_ingress" {
  command = plan

  assert {
    condition     = aws_budgets_budget.monthly.limit_amount == "10"
    error_message = "the budget is 10 USD"
  }
}

run "load_balancers_only_accept_single_addresses" {
  command = plan
  variables {
    alb_ingress_cidrs = ["0.0.0.0/0"]
  }
  expect_failures = [var.alb_ingress_cidrs]
}

run "immutable_subject_prefix_reaches_the_deploy_role" {
  command = plan
  variables {
    github_subject_prefix = "repo:octo-user@1001/ecs-canary-reference@2002"
  }

  assert {
    condition     = contains(module.deployer.allowed_subjects, "repo:octo-user@1001/ecs-canary-reference@2002:ref:refs/heads/main")
    error_message = "the lab passes the subject prefix to the deploy role"
  }
}

run "application_registry_and_trust" {
  command = plan
  variables {
    application_subject_prefixes = ["repo:octo-user@1001/canary-demo-app@3003"]
  }

  assert {
    condition     = aws_ecr_repository.app.name == "canary-demo-app" && aws_ecr_repository.app.image_tag_mutability == "IMMUTABLE"
    error_message = "the application images live in an immutable-tag ECR repository named canary-demo-app"
  }
  assert {
    condition     = contains(module.deployer.allowed_subjects, "repo:octo-user@1001/canary-demo-app@3003:environment:lab-prod-full-rollout")
    error_message = "the application repository is trusted on the approval environments"
  }
  assert {
    condition     = contains(keys(output.github_variables), "ECR_REPOSITORY_URL")
    error_message = "the registry address is a repository variable"
  }
}
