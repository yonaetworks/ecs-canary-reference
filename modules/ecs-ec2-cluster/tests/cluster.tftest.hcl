mock_provider "aws" {
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}" }
  }
  mock_data "aws_ssm_parameter" {
    defaults = { value = "ami-0123456789abcdef0" }
  }
}

variables {
  name       = "demo"
  vpc_id     = "vpc-0123456789abcdef0"
  subnet_ids = ["subnet-aaaa1111", "subnet-bbbb2222"]
}

run "graviton_ecs_optimized_instances" {
  command = plan

  assert {
    condition     = aws_launch_template.this.instance_type == "t4g.small"
    error_message = "the default instance type is t4g.small (arm64)"
  }
  assert {
    condition     = data.aws_ssm_parameter.ami.name == "/aws/service/ecs/optimized-ami/amazon-linux-2023/arm64/recommended/image_id"
    error_message = "the AMI is the ECS-optimized Amazon Linux 2023 arm64 image"
  }
}

run "capacity_provider_with_managed_scaling" {
  command = plan

  assert {
    condition     = aws_ecs_capacity_provider.this.auto_scaling_group_provider[0].managed_scaling[0].status == "ENABLED"
    error_message = "managed scaling must be on, so the 2x capacity of a deployment can be placed"
  }
  assert {
    condition     = aws_autoscaling_group.this.max_size >= 2
    error_message = "the group must be able to grow to fit both revisions during a deployment"
  }
}
