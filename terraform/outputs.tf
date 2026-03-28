# ============================================
# AKS
# ============================================

output "aks_cluster_name" {
  description = "AKS cluster name"
  value       = azurerm_kubernetes_cluster.aks.name
}

output "aks_kube_config_command" {
  description = "Command to configure kubectl"
  value       = "az aks get-credentials --resource-group ${azurerm_resource_group.main.name} --name ${azurerm_kubernetes_cluster.aks.name}"
}

# ============================================
# ACR
# ============================================

output "acr_login_server" {
  description = "ACR login server URL"
  value       = azurerm_container_registry.acr.login_server
}

output "acr_admin_username" {
  description = "ACR admin username"
  value       = azurerm_container_registry.acr.admin_username
}

output "acr_admin_password" {
  description = "ACR admin password"
  value       = azurerm_container_registry.acr.admin_password
  sensitive   = true
}

# ============================================
# PostgreSQL Connection Strings
# ============================================

output "postgres_auth_host" {
  description = "PostgreSQL host for auth-service"
  value       = azurerm_postgresql_flexible_server.auth.fqdn
}

output "postgres_auth_connection_string" {
  description = "PostgreSQL connection string for auth-service"
  value       = "postgres://${var.postgres_admin_user}:${var.postgres_admin_password}@${azurerm_postgresql_flexible_server.auth.fqdn}:5432/auth_db?sslmode=require"
  sensitive   = true
}

output "postgres_flags_host" {
  description = "PostgreSQL host for flag-service"
  value       = azurerm_postgresql_flexible_server.flags.fqdn
}

output "postgres_flags_connection_string" {
  description = "PostgreSQL connection string for flag-service"
  value       = "postgres://${var.postgres_admin_user}:${var.postgres_admin_password}@${azurerm_postgresql_flexible_server.flags.fqdn}:5432/flags_db?sslmode=require"
  sensitive   = true
}

output "postgres_targeting_host" {
  description = "PostgreSQL host for targeting-service"
  value       = azurerm_postgresql_flexible_server.targeting.fqdn
}

output "postgres_targeting_connection_string" {
  description = "PostgreSQL connection string for targeting-service"
  value       = "postgres://${var.postgres_admin_user}:${var.postgres_admin_password}@${azurerm_postgresql_flexible_server.targeting.fqdn}:5432/targeting_db?sslmode=require"
  sensitive   = true
}

# ============================================
# Redis
# ============================================

output "redis_host" {
  description = "Redis hostname"
  value       = azurerm_redis_cache.main.hostname
}

output "redis_port" {
  description = "Redis non-SSL port"
  value       = azurerm_redis_cache.main.port
}

output "redis_connection_string" {
  description = "Redis connection string"
  value       = "redis://:${azurerm_redis_cache.main.primary_access_key}@${azurerm_redis_cache.main.hostname}:${azurerm_redis_cache.main.port}"
  sensitive   = true
}

output "redis_primary_key" {
  description = "Redis primary access key"
  value       = azurerm_redis_cache.main.primary_access_key
  sensitive   = true
}

# ============================================
# Service Bus (SQS equivalent)
# ============================================

output "servicebus_namespace" {
  description = "Service Bus namespace"
  value       = azurerm_servicebus_namespace.main.name
}

output "servicebus_connection_string" {
  description = "Service Bus connection string"
  value       = azurerm_servicebus_namespace.main.default_primary_connection_string
  sensitive   = true
}

output "servicebus_queue_name" {
  description = "Service Bus queue name"
  value       = azurerm_servicebus_queue.evaluation_events.name
}

# ============================================
# Cosmos DB (DynamoDB equivalent)
# ============================================

output "cosmosdb_account_name" {
  description = "Cosmos DB account name"
  value       = azurerm_cosmosdb_account.main.name
}

output "cosmosdb_connection_string" {
  description = "Cosmos DB Table API connection string"
  value       = "DefaultEndpointsProtocol=https;AccountName=${azurerm_cosmosdb_account.main.name};AccountKey=${azurerm_cosmosdb_account.main.primary_key};TableEndpoint=https://${azurerm_cosmosdb_account.main.name}.table.cosmos.azure.com:443/;"
  sensitive   = true
}

output "cosmosdb_table_name" {
  description = "Cosmos DB table name"
  value       = azurerm_cosmosdb_table.evaluation_events.name
}

# ============================================
# Resource Group
# ============================================

output "resource_group_name" {
  description = "Resource group name"
  value       = azurerm_resource_group.main.name
}
