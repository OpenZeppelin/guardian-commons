output "cluster_name" {
  value = aws_ecs_cluster.this.name
}

output "service_name" {
  value = aws_ecs_service.this.name
}

output "task_definition_arn" {
  value = aws_ecs_task_definition.this.arn
}

output "task_role_arn" {
  value = aws_iam_role.task.arn
}

output "task_role_name" {
  value = aws_iam_role.task.name
}

output "execution_role_arn" {
  value = aws_iam_role.execution.arn
}

output "tasks_security_group_id" {
  value = aws_security_group.tasks.id
}

output "log_group_name" {
  value = aws_cloudwatch_log_group.server.name
}

output "load_balancer_arn" {
  value = aws_lb.this.arn
}

output "load_balancer_arn_suffix" {
  value = aws_lb.this.arn_suffix
}

output "load_balancer_dns_name" {
  value = aws_lb.this.dns_name
}

output "load_balancer_zone_id" {
  value = aws_lb.this.zone_id
}

output "target_group_arn_suffix" {
  value = aws_lb_target_group.this.arn_suffix
}

output "container_definitions" {
  description = "The task's container definitions (secret ARNs only, never values), for the product's own checks and tests."
  value       = aws_ecs_task_definition.this.container_definitions
}

output "desired_count" {
  value = aws_ecs_service.this.desired_count
}

output "metrics_log_group_name" {
  description = "Where the metrics sidecar writes EMF events; null without one."
  value       = one(aws_cloudwatch_log_group.metrics[*].name)
}
