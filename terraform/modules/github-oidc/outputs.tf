output "role_arn" {
  value = aws_iam_role.deploy.arn
}

output "trusted_subjects" {
  description = "The token subjects the role accepts; the repository's OIDC subject template must produce these."
  value       = local.subjects
}
