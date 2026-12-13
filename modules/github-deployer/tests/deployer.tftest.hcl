mock_provider "aws" {
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}" }
  }
}

variables {
  name               = "demo"
  github_repository  = "octo-user/ecs-canary-reference"
  execution_role_arn = "arn:aws:iam::111122223333:role/demo-task-execution"
  cluster_arn        = "arn:aws:ecs:us-east-1:111122223333:cluster/demo"
  service_name       = "demo"
}

run "trust_is_limited_to_the_repository" {
  command = plan

  assert {
    condition     = contains(local.allowed_subjects, "repo:octo-user/ecs-canary-reference:ref:refs/heads/main")
    error_message = "the main branch of the repository must be trusted"
  }
  assert {
    condition     = alltrue([for s in local.allowed_subjects : startswith(s, "repo:octo-user/ecs-canary-reference:")])
    error_message = "no other repository may assume the deploy role"
  }
}

run "rejects_a_bad_repository_name" {
  command = plan
  variables {
    github_repository = "not-a-repo"
  }
  expect_failures = [var.github_repository]
}
