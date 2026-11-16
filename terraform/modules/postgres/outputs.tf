output "instance_identifier" {
  value = aws_db_instance.this.identifier
}

output "address" {
  value = aws_db_instance.this.address
}

output "port" {
  value = aws_db_instance.this.port
}

output "client_security_group_id" {
  description = "Attach to anything that connects to the database."
  value       = aws_security_group.client.id
}

output "database_url_secret" {
  description = "For the service module's secrets map. Pinned to the version this apply wrote, so a task never starts with a URL that does not match the password."
  value = {
    arn        = aws_secretsmanager_secret.database_url.arn
    version_id = aws_secretsmanager_secret_version.database_url.version_id
  }
}

output "ca_bundle" {
  description = "For the service module's ca_bundle input. Pinned to the version this apply wrote, so a changed bundle changes the task definition and replaces running tasks."
  value = {
    secret_arn = aws_secretsmanager_secret.ca_bundle.arn
    version_id = aws_secretsmanager_secret_version.ca_bundle.version_id
    path       = var.ca_bundle_path
  }
}

output "max_connections" {
  description = "Postgres max_connections as configured: in effect after the instance's next reboot (and, for a class change, after the maintenance window). Clients may use this minus 3 (superuser reserve) minus their own operator sessions."
  value       = local.max_connections
}
