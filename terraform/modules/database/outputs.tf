output "auth_connection_string" {
  sensitive = true
  value     = azurerm_key_vault_secret.pg_auth.value
}
output "flags_connection_string" {
  sensitive = true
  value     = azurerm_key_vault_secret.pg_flags.value
}
output "targeting_connection_string" {
  sensitive = true
  value     = azurerm_key_vault_secret.pg_targeting.value
}
output "auth_fqdn"      { value = azurerm_postgresql_flexible_server.instances["auth"].fqdn }
output "flags_fqdn"     { value = azurerm_postgresql_flexible_server.instances["flags"].fqdn }
output "targeting_fqdn" { value = azurerm_postgresql_flexible_server.instances["targeting"].fqdn }
