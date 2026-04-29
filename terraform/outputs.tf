output "aks_kube_config_command" {
  description = "Comando para configurar kubectl"
  value       = "az aks get-credentials --resource-group rg-${local.prefix} --name ${module.aks.cluster_name}"
}

output "acr_login_server" {
  value = module.registry.acr_login_server
}

output "key_vault_uri" {
  value = module.security.key_vault_uri
}

output "application_insights_connection_string" {
  value     = module.monitoring.connection_string
  sensitive = true
}

output "application_insights_instrumentation_key" {
  value     = module.monitoring.instrumentation_key
  sensitive = true
}

output "postgres_auth_connection_string" {
  value     = module.database.auth_connection_string
  sensitive = true
}

output "postgres_flags_connection_string" {
  value     = module.database.flags_connection_string
  sensitive = true
}

output "postgres_targeting_connection_string" {
  value     = module.database.targeting_connection_string
  sensitive = true
}

output "redis_connection_string" {
  value     = module.messaging.redis_connection_string
  sensitive = true
}

output "servicebus_connection_string" {
  value     = module.messaging.servicebus_connection_string
  sensitive = true
}

output "cosmosdb_connection_string" {
  value     = module.messaging.cosmosdb_connection_string
  sensitive = true
}
