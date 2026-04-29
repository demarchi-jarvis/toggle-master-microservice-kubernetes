output "key_vault_id"  { value = azurerm_key_vault.main.id }
output "key_vault_uri" { value = azurerm_key_vault.main.vault_uri }
output "key_vault_name" { value = azurerm_key_vault.main.name }

output "identity_client_ids" {
  description = "Map namespace → client_id da Managed Identity"
  value = {
    for ns, identity in azurerm_user_assigned_identity.services :
    ns => identity.client_id
  }
}

output "identity_principal_ids" {
  value = {
    for ns, identity in azurerm_user_assigned_identity.services :
    ns => identity.principal_id
  }
}
