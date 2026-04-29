# ============================================================
# Módulo: Database
# 3x PostgreSQL Flexible Server — equivalente ao RDS da AWS
# ============================================================

locals {
  instances = {
    auth      = { zone = "3", db = "auth_db" }
    flags     = { zone = "1", db = "flags_db" }
    targeting = { zone = "1", db = "targeting_db" }
  }
}

resource "azurerm_postgresql_flexible_server" "instances" {
  for_each            = local.instances
  name                = "pg-${each.key}-${var.prefix}"
  resource_group_name = var.resource_group_name
  location            = var.location
  version             = "15"
  zone                = each.value.zone
  sku_name            = var.sku
  tags                = var.tags

  administrator_login    = var.admin_user
  administrator_password = var.admin_password

  storage_mb   = 32768
  backup_retention_days  = 7
  geo_redundant_backup_enabled = false

  # SSL obrigatório
  lifecycle {
    ignore_changes = [zone, high_availability]
  }
}

resource "azurerm_postgresql_flexible_server_database" "dbs" {
  for_each  = local.instances
  name      = each.value.db
  server_id = azurerm_postgresql_flexible_server.instances[each.key].id
  charset   = "UTF8"
  collation = "en_US.utf8"
}

# Firewall: regra especial 0.0.0.0→0.0.0.0 habilita "Allow Azure Services" no portal.
# Em produção avançada, substituir por Private Endpoints + VNet integration.
#tfsec:ignore:azure-database-no-public-firewall-access
resource "azurerm_postgresql_flexible_server_firewall_rule" "azure_services" {
  for_each         = local.instances
  name             = "AllowAzureServices"
  server_id        = azurerm_postgresql_flexible_server.instances[each.key].id
  start_ip_address = "0.0.0.0" #tfsec:ignore:azure-database-no-public-firewall-access
  end_ip_address   = "0.0.0.0"
}

# Armazena connection strings no Key Vault
resource "azurerm_key_vault_secret" "pg_auth" {
  name         = "auth-database-url"
  value        = "postgres://${var.admin_user}:${var.admin_password}@${azurerm_postgresql_flexible_server.instances["auth"].fqdn}:5432/auth_db?sslmode=require"
  key_vault_id = var.key_vault_id
}

resource "azurerm_key_vault_secret" "pg_flags" {
  name         = "flags-database-url"
  value        = "postgres://${var.admin_user}:${var.admin_password}@${azurerm_postgresql_flexible_server.instances["flags"].fqdn}:5432/flags_db?sslmode=require"
  key_vault_id = var.key_vault_id
}

resource "azurerm_key_vault_secret" "pg_targeting" {
  name         = "targeting-database-url"
  value        = "postgres://${var.admin_user}:${var.admin_password}@${azurerm_postgresql_flexible_server.instances["targeting"].fqdn}:5432/targeting_db?sslmode=require"
  key_vault_id = var.key_vault_id
}
