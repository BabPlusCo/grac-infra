# ---------------------------------------------------------------------------
# pipeline
#
# One CodePipeline + one CodeBuild project per environment. The application
# repository's buildspec.yml builds the GraspCore image, pushes to ECR, runs
# migrations, and rolls web + worker ECS services.
# ---------------------------------------------------------------------------

data "aws_caller_identity" "current" {}

data "aws_region" "current" {}

module "naming" {
  source      = "../naming"
  client_name = var.client_name
  environment = var.environment

  resource_types = [
    "pipeline",
    "codebuild",
    "role-codebuild",
    "role-codepipeline",
    "log-codebuild",
  ]
}

locals {
  build_environment_variables = merge(
    {
      AWS_ACCOUNT_ID     = data.aws_caller_identity.current.account_id
      AWS_DEFAULT_REGION = data.aws_region.current.region
      ENVIRONMENT        = var.environment
      ECS_CLUSTER        = var.ecs_cluster_name
    },
    var.extra_environment_variables,
  )
}

module "artifacts" {
  source = "../s3"

  client_name                 = var.client_name
  environment                 = var.environment
  bucket_name_suffix_strategy = "account_id"

  buckets = {
    pipeline-artifacts = {
      kms_key_arn        = var.kms_key_arn
      versioning_enabled = false
      force_destroy      = var.artifact_bucket_force_destroy

      lifecycle_rules = [{
        id                                     = "expire-build-artifacts"
        enabled                                = true
        expiration_days                        = 30
        abort_incomplete_multipart_upload_days = 3
      }]
    }
  }
}

resource "aws_cloudwatch_log_group" "codebuild" {
  name              = module.naming.names["log-codebuild"]
  retention_in_days = var.log_retention_in_days
  kms_key_id        = var.kms_key_arn
}

data "aws_iam_policy_document" "codebuild_assume_role" {
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["codebuild.amazonaws.com"]
    }

    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [data.aws_caller_identity.current.account_id]
    }
  }
}

resource "aws_iam_role" "codebuild" {
  name               = module.naming.names["role-codebuild"]
  description        = "Builds and deploys GraspCore app image to ${var.environment}"
  assume_role_policy = data.aws_iam_policy_document.codebuild_assume_role.json
}

data "aws_iam_policy_document" "codebuild" {
  statement {
    sid    = "WriteBuildLogs"
    effect = "Allow"

    actions = [
      "logs:CreateLogStream",
      "logs:PutLogEvents",
    ]

    resources = ["${aws_cloudwatch_log_group.codebuild.arn}:*"]
  }

  statement {
    sid       = "ECRAuthorization"
    effect    = "Allow"
    actions   = ["ecr:GetAuthorizationToken"]
    resources = ["*"]
  }

  statement {
    sid    = "PushToRepositories"
    effect = "Allow"

    actions = [
      "ecr:BatchCheckLayerAvailability",
      "ecr:CompleteLayerUpload",
      "ecr:InitiateLayerUpload",
      "ecr:PutImage",
      "ecr:UploadLayerPart",
      "ecr:BatchGetImage",
      "ecr:GetDownloadUrlForLayer",
      "ecr:DescribeImages",
    ]

    resources = var.ecr_repository_arns
  }

  statement {
    sid    = "ManageTaskDefinitions"
    effect = "Allow"

    actions = [
      "ecs:RegisterTaskDefinition",
      "ecs:DescribeTaskDefinition",
    ]

    resources = ["*"]
  }

  statement {
    sid    = "UpdateServices"
    effect = "Allow"

    actions = [
      "ecs:DescribeServices",
      "ecs:UpdateService",
    ]

    resources = var.ecs_service_arns
  }

  statement {
    sid    = "RunMigrationTasks"
    effect = "Allow"

    actions = [
      "ecs:RunTask",
      "ecs:DescribeTasks",
      "ecs:StopTask",
    ]

    resources = ["*"]

    condition {
      test     = "ArnEquals"
      variable = "ecs:cluster"
      values   = [var.ecs_cluster_arn]
    }
  }

  statement {
    sid    = "PassTaskRolesToECS"
    effect = "Allow"

    actions = ["iam:PassRole"]

    resources = var.pass_role_arns

    condition {
      test     = "StringEquals"
      variable = "iam:PassedToService"
      values   = ["ecs-tasks.amazonaws.com"]
    }
  }

  statement {
    sid    = "ReadWritePipelineArtifacts"
    effect = "Allow"

    actions = [
      "s3:GetObject",
      "s3:GetObjectVersion",
      "s3:PutObject",
      "s3:GetBucketAcl",
      "s3:GetBucketLocation",
    ]

    resources = [
      module.artifacts.bucket_arns["pipeline-artifacts"],
      "${module.artifacts.bucket_arns["pipeline-artifacts"]}/*",
    ]
  }

  statement {
    sid    = "UseArtifactAndLogKey"
    effect = "Allow"

    actions = [
      "kms:Decrypt",
      "kms:GenerateDataKey",
    ]

    resources = [var.kms_key_arn]
  }
}

resource "aws_iam_role_policy" "codebuild" {
  name   = module.naming.names["role-codebuild"]
  role   = aws_iam_role.codebuild.id
  policy = data.aws_iam_policy_document.codebuild.json
}

resource "aws_codebuild_project" "this" {
  name          = module.naming.names["codebuild"]
  description   = "Builds and deploys GraspCore from ${var.source_repository_id}@${var.source_branch}"
  service_role  = aws_iam_role.codebuild.arn
  build_timeout = var.build_timeout_minutes

  artifacts {
    type = "CODEPIPELINE"
  }

  environment {
    compute_type                = var.build_compute_type
    image                       = var.build_image
    type                        = "LINUX_CONTAINER"
    privileged_mode             = true
    image_pull_credentials_type = "CODEBUILD"

    dynamic "environment_variable" {
      for_each = local.build_environment_variables

      content {
        name  = environment_variable.key
        value = environment_variable.value
        type  = "PLAINTEXT"
      }
    }
  }

  logs_config {
    cloudwatch_logs {
      group_name = aws_cloudwatch_log_group.codebuild.name
    }
  }

  cache {
    type  = "LOCAL"
    modes = ["LOCAL_DOCKER_LAYER_CACHE", "LOCAL_SOURCE_CACHE"]
  }

  source {
    type      = "CODEPIPELINE"
    buildspec = var.buildspec_path
  }

  tags = {
    Name = module.naming.names["codebuild"]
  }
}

data "aws_iam_policy_document" "codepipeline_assume_role" {
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["codepipeline.amazonaws.com"]
    }

    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [data.aws_caller_identity.current.account_id]
    }
  }
}

resource "aws_iam_role" "codepipeline" {
  name               = module.naming.names["role-codepipeline"]
  description        = "Orchestrates the ${var.environment} deployment pipeline"
  assume_role_policy = data.aws_iam_policy_document.codepipeline_assume_role.json
}

data "aws_iam_policy_document" "codepipeline" {
  statement {
    sid    = "ReadWritePipelineArtifacts"
    effect = "Allow"

    actions = [
      "s3:GetObject",
      "s3:GetObjectVersion",
      "s3:PutObject",
      "s3:GetBucketVersioning",
      "s3:GetBucketLocation",
    ]

    resources = [
      module.artifacts.bucket_arns["pipeline-artifacts"],
      "${module.artifacts.bucket_arns["pipeline-artifacts"]}/*",
    ]
  }

  statement {
    sid    = "RunTheBuildProject"
    effect = "Allow"

    actions = [
      "codebuild:StartBuild",
      "codebuild:BatchGetBuilds",
    ]

    resources = [aws_codebuild_project.this.arn]
  }

  statement {
    sid       = "UseSourceConnection"
    effect    = "Allow"
    actions   = ["codestar-connections:UseConnection", "codeconnections:UseConnection"]
    resources = [var.source_connection_arn]
  }

  statement {
    sid    = "UseArtifactKey"
    effect = "Allow"

    actions = [
      "kms:Decrypt",
      "kms:GenerateDataKey",
    ]

    resources = [var.kms_key_arn]
  }
}

data "aws_iam_policy_document" "codepipeline_approval_notify" {
  count = var.approval_sns_topic_arn != null ? 1 : 0

  statement {
    sid       = "PublishApprovalNotification"
    effect    = "Allow"
    actions   = ["sns:Publish"]
    resources = [var.approval_sns_topic_arn]
  }
}

resource "aws_iam_role_policy" "codepipeline_approval_notify" {
  count = var.approval_sns_topic_arn != null ? 1 : 0

  name   = "${module.naming.names["role-codepipeline"]}-approval"
  role   = aws_iam_role.codepipeline.id
  policy = data.aws_iam_policy_document.codepipeline_approval_notify[0].json
}

resource "aws_iam_role_policy" "codepipeline" {
  name   = module.naming.names["role-codepipeline"]
  role   = aws_iam_role.codepipeline.id
  policy = data.aws_iam_policy_document.codepipeline.json
}

resource "aws_codepipeline" "this" {
  name          = module.naming.names["pipeline"]
  role_arn      = aws_iam_role.codepipeline.arn
  pipeline_type = "V2"

  artifact_store {
    type     = "S3"
    location = module.artifacts.bucket_ids["pipeline-artifacts"]

    encryption_key {
      id   = var.kms_key_arn
      type = "KMS"
    }
  }

  stage {
    name = "Source"

    action {
      name             = "Source"
      category         = "Source"
      owner            = "AWS"
      provider         = "CodeStarSourceConnection"
      version          = "1"
      output_artifacts = ["source"]

      configuration = {
        ConnectionArn    = var.source_connection_arn
        FullRepositoryId = var.source_repository_id
        BranchName       = var.source_branch
        DetectChanges    = "true"
      }
    }
  }

  # Gate before the build, because the build also migrates and deploys.
  dynamic "stage" {
    for_each = var.manual_approval_enabled ? [1] : []

    content {
      name = "Approval"

      action {
        name     = "ApproveDeploy"
        category = "Approval"
        owner    = "AWS"
        provider = "Manual"
        version  = "1"

        configuration = merge(
          { CustomData = "Approve to build, migrate and deploy ${var.environment}." },
          var.approval_sns_topic_arn != null ? { NotificationArn = var.approval_sns_topic_arn } : {},
        )
      }
    }
  }

  stage {
    name = "BuildAndDeploy"

    action {
      name            = "BuildAndDeploy"
      category        = "Build"
      owner           = "AWS"
      provider        = "CodeBuild"
      version         = "1"
      input_artifacts = ["source"]

      configuration = {
        ProjectName = aws_codebuild_project.this.name
      }
    }
  }

  tags = {
    Name = module.naming.names["pipeline"]
  }
}
