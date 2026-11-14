# One deploy role per GitHub environment. The trust policy matches the
# token's `sub`, which GitHub must be told to build as
#   repo:<owner>/<repo>:environment:<env>:job_workflow_ref:<owner>/<repo>/<workflow>@<ref>
# (see the README: one `gh api` call per repository). Matching on the
# workflow file and ref, not just the environment, means a job in another
# workflow, or the same workflow edited on a branch, cannot assume the role
# even if it targets the same environment.

locals {
  issuer = "token.actions.githubusercontent.com"
  subjects = [
    for pair in setproduct(concat([var.environment], var.additional_environments), var.workflow_refs) :
    "repo:${var.repository}:environment:${pair[0]}:job_workflow_ref:${var.repository}/${var.workflow_path}@${pair[1]}"
  ]
  provider_arn = var.create_provider ? aws_iam_openid_connect_provider.github[0].arn : data.aws_iam_openid_connect_provider.github[0].arn
}

resource "aws_iam_openid_connect_provider" "github" {
  count          = var.create_provider ? 1 : 0
  url            = "https://${local.issuer}"
  client_id_list = ["sts.amazonaws.com"]
  tags           = var.tags
}

data "aws_iam_openid_connect_provider" "github" {
  count = var.create_provider ? 0 : 1
  url   = "https://${local.issuer}"
}

data "aws_iam_policy_document" "trust" {
  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]
    principals {
      type        = "Federated"
      identifiers = [local.provider_arn]
    }
    condition {
      test     = "StringEquals"
      variable = "${local.issuer}:aud"
      values   = ["sts.amazonaws.com"]
    }
    condition {
      test     = "StringLike"
      variable = "${local.issuer}:sub"
      values   = local.subjects
    }
  }
}

resource "aws_iam_role" "deploy" {
  name                 = var.role_name
  assume_role_policy   = data.aws_iam_policy_document.trust.json
  max_session_duration = var.max_session_seconds
  permissions_boundary = var.permissions_boundary_arn
  tags                 = var.tags
}

resource "aws_iam_role_policy_attachment" "deploy" {
  for_each   = toset(var.policy_arns)
  role       = aws_iam_role.deploy.name
  policy_arn = each.key
}

# State access for this stack only: read and write its state, create and
# remove its lock file, nothing else in the bucket.
data "aws_iam_policy_document" "state" {
  statement {
    sid       = "ListThisStackOnly"
    actions   = ["s3:ListBucket"]
    resources = [var.state_bucket_arn]
    condition {
      test     = "StringLike"
      variable = "s3:prefix"
      # init also lists the workspace prefix (env:/), even with only the
      # default workspace.
      values = ["${var.state_key_prefix}*", "env:/*"]
    }
  }

  statement {
    sid       = "CheckVersioning"
    actions   = ["s3:GetBucketVersioning"]
    resources = [var.state_bucket_arn]
  }

  statement {
    sid       = "ReadWriteState"
    actions   = ["s3:GetObject", "s3:PutObject"]
    resources = ["${var.state_bucket_arn}/${var.state_key_prefix}*"]
  }

  statement {
    sid       = "ReleaseLock"
    actions   = ["s3:DeleteObject"]
    resources = ["${var.state_bucket_arn}/${var.state_key_prefix}*.tflock"]
  }

  statement {
    sid       = "StateKey"
    actions   = ["kms:Decrypt", "kms:Encrypt", "kms:GenerateDataKey"]
    resources = [var.state_kms_key_arn]
  }
}

resource "aws_iam_role_policy" "state" {
  name   = "terraform-state"
  role   = aws_iam_role.deploy.id
  policy = data.aws_iam_policy_document.state.json
}
