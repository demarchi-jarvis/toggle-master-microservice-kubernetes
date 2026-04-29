output "redis_connection_string" {
  sensitive = true
  value     = azurerm_key_vault_secret.redis_url.value
}
output "servicebus_connection_string" {
  sensitive = true
  value     = azurerm_servicebus_namespace.main.default_primary_connection_string
}
output "cosmosdb_connection_string" {
  sensitive = true
  value     = azurerm_key_vault_secret.cosmosdb_conn.value
}
output "servicebus_queue_name" { value = azurerm_servicebus_queue.evaluation_events.name }
output "cosmosdb_table_name"   { value = azurerm_cosmosdb_table.evaluation_events.name }
