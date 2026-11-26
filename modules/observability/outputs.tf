output "dashboard_name" {
  value = aws_cloudwatch_dashboard.this.dashboard_name
}

output "alarm_names" {
  value = { for key, alarm in aws_cloudwatch_metric_alarm.this : key => alarm.alarm_name }
}
