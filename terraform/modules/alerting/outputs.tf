output "topic_arn" {
  value = aws_sns_topic.alarms.arn
}

output "alarm_names" {
  value = concat(
    [
      aws_cloudwatch_metric_alarm.no_healthy_targets.alarm_name,
      aws_cloudwatch_metric_alarm.unhealthy_targets.alarm_name,
      aws_cloudwatch_metric_alarm.target_5xx_rate.alarm_name,
      aws_cloudwatch_metric_alarm.load_balancer_5xx.alarm_name,
      aws_cloudwatch_metric_alarm.p99_latency.alarm_name,
      aws_cloudwatch_metric_alarm.cpu.alarm_name,
      aws_cloudwatch_metric_alarm.memory.alarm_name,
      aws_cloudwatch_metric_alarm.error_lines.alarm_name,
    ],
    aws_cloudwatch_metric_alarm.metrics_missing[*].alarm_name,
    aws_cloudwatch_metric_alarm.db_cpu[*].alarm_name,
    aws_cloudwatch_metric_alarm.db_free_storage[*].alarm_name,
    aws_cloudwatch_metric_alarm.db_freeable_memory[*].alarm_name,
  )
}
