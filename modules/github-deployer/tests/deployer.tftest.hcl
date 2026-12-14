mock_provider "aws" {
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}" }
  }
  mock_data "aws_caller_identity" {
    defaults = { account_id = "111122223333" }
  }
}

variables {
  name              = "demo"
  github_repository = "octo-user/ecs-canary-reference"
  approval_environments = [
    "lab-nonprod-dark-review",
    "lab-prod-dark-review",
    "lab-prod-full-rollout",
  ]
  services = {
    "demo-nonprod" = {
      cluster_arn        = "arn:aws:ecs:us-east-1:111122223333:cluster/demo"
      execution_role_arn = "arn:aws:iam::111122223333:role/demo-nonprod-execution"
    }
    "demo-prod" = {
      cluster_arn        = "arn:aws:ecs:us-east-1:111122223333:cluster/demo"
      execution_role_arn = "arn:aws:iam::111122223333:role/demo-prod-execution"
    }
  }
}

run "trust_is_main_plus_exactly_the_approval_environments" {
  command = plan

  assert {
    condition = toset(local.allowed_subjects) == toset([
      "repo:octo-user/ecs-canary-reference:ref:refs/heads/main",
      "repo:octo-user/ecs-canary-reference:environment:lab-nonprod-dark-review",
      "repo:octo-user/ecs-canary-reference:environment:lab-prod-dark-review",
      "repo:octo-user/ecs-canary-reference:environment:lab-prod-full-rollout",
    ])
    error_message = "only main and the three approval environments may assume the deploy role"
  }
}

run "permissions_are_limited_to_the_listed_services" {
  command = plan

  assert {
    condition = toset(local.service_arns) == toset([
      "arn:aws:ecs:us-east-1:111122223333:service/demo/demo-nonprod",
      "arn:aws:ecs:us-east-1:111122223333:service/demo/demo-prod",
    ])
    error_message = "UpdateService must be limited to the two listed services"
  }
  assert {
    # Measured live: AWS authorizes ContinueServiceDeployment against BOTH the service
    # ARN and the service-deployment ARN; denying either one fails the release.
    condition = toset(flatten([
      for s in data.aws_iam_policy_document.deploy.statement : s.resources if s.sid == "EcsReleasePause"
      ])) == toset([
      "arn:aws:ecs:us-east-1:111122223333:service/demo/demo-nonprod",
      "arn:aws:ecs:us-east-1:111122223333:service/demo/demo-prod",
      "arn:aws:ecs:us-east-1:111122223333:service-deployment/demo/demo-nonprod/*",
      "arn:aws:ecs:us-east-1:111122223333:service-deployment/demo/demo-prod/*",
    ])
    error_message = "ContinueServiceDeployment must be allowed on exactly the listed service ARNs"
  }
  assert {
    condition = toset(local.execution_role_arns) == toset([
      "arn:aws:iam::111122223333:role/demo-nonprod-execution",
      "arn:aws:iam::111122223333:role/demo-prod-execution",
    ])
    error_message = "PassRole must be limited to the two execution roles"
  }
  assert {
    condition = toset(flatten([
      for s in data.aws_iam_policy_document.deploy.statement : s.resources if s.sid == "EcsDeploy"
    ])) == toset(local.service_arns)
    error_message = "the EcsDeploy statement must use the listed service ARNs"
  }
}

run "no_image_registry" {
  command = plan

  assert {
    condition     = length([for s in data.aws_iam_policy_document.deploy.statement : s.sid if startswith(s.sid, "Ecr")]) == 0
    error_message = "the lab builds no image, so the deploy role needs no ECR permission"
  }
}

run "rejects_a_bad_repository_name" {
  command = plan
  variables {
    github_repository = "not-a-repo"
  }
  expect_failures = [var.github_repository]
}

run "immutable_subject_prefix_replaces_the_repository_name" {
  command = plan
  variables {
    github_subject_prefix = "repo:octo-user@1001/ecs-canary-reference@2002"
  }

  assert {
    condition = toset(local.allowed_subjects) == toset([
      "repo:octo-user@1001/ecs-canary-reference@2002:ref:refs/heads/main",
      "repo:octo-user@1001/ecs-canary-reference@2002:environment:lab-nonprod-dark-review",
      "repo:octo-user@1001/ecs-canary-reference@2002:environment:lab-prod-dark-review",
      "repo:octo-user@1001/ecs-canary-reference@2002:environment:lab-prod-full-rollout",
    ])
    error_message = "with GitHub immutable subjects the trust uses the given prefix"
  }
}

run "subject_prefix_must_name_this_repository" {
  command = plan
  variables {
    github_subject_prefix = "repo:someone-else@1/other@2"
  }
  expect_failures = [var.github_subject_prefix]
}

run "application_repositories_are_trusted_on_main_and_their_environments" {
  command = plan
  variables {
    application_subject_prefixes = ["repo:octo-user@1001/demo-app@3003"]
  }

  assert {
    condition = toset(local.allowed_subjects) == toset([
      "repo:octo-user/ecs-canary-reference:ref:refs/heads/main",
      "repo:octo-user/ecs-canary-reference:environment:lab-nonprod-dark-review",
      "repo:octo-user/ecs-canary-reference:environment:lab-prod-dark-review",
      "repo:octo-user/ecs-canary-reference:environment:lab-prod-full-rollout",
      "repo:octo-user@1001/demo-app@3003:ref:refs/heads/main",
      "repo:octo-user@1001/demo-app@3003:environment:lab-nonprod-dark-review",
      "repo:octo-user@1001/demo-app@3003:environment:lab-prod-dark-review",
      "repo:octo-user@1001/demo-app@3003:environment:lab-prod-full-rollout",
    ])
    error_message = "an application repository gets main and the approval environments, nothing else"
  }
}

run "application_prefix_must_be_a_single_repository" {
  command = plan
  variables {
    application_subject_prefixes = ["repo:octo-user/*"]
  }
  expect_failures = [var.application_subject_prefixes]
}

run "image_push_is_limited_to_the_listed_registries" {
  command = plan
  variables {
    ecr_repository_arns = ["arn:aws:ecr:us-east-1:111122223333:repository/demo-app"]
  }

  assert {
    condition = toset(flatten([
      for s in data.aws_iam_policy_document.deploy.statement : s.resources if s.sid == "EcrPush"
    ])) == toset(["arn:aws:ecr:us-east-1:111122223333:repository/demo-app"])
    error_message = "image push must be limited to the listed repositories"
  }
  assert {
    condition = toset(flatten([
      for s in data.aws_iam_policy_document.deploy.statement : s.actions if s.sid == "EcrAuth"
    ])) == toset(["ecr:GetAuthorizationToken"])
    error_message = "only the registry login is allowed on *"
  }
}
