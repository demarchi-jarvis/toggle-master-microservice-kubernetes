# ============================================================
# Módulo: Messaging
# Redis + Service Bus (Standard) + Cosmos DB
# Equivalente ao ElastiCache + SQS + DynamoDB da AWS
#
# Fix: Service Bus upgrade de Basic → Standard
#   Basic: sem dead-letter, sem topics
#   Standard: dead-letter queue, message sessions, topics
# ============================================================

# -------- Redis (equivalente ao ElastiCache) --------

resource "azurerm_redis_cache" "main" {
  name                = "redis-${var.prefix}"
  location            = var.location
  resource_group_name = var.resource_group_name
  capacity            = var.redis_capacity
  family              = "C"
  #tfsec:ignore:azure-database-redis-no-in-cluster-password -- SKU Basic aceitável para curso; usar Standard/Premium em produção crítica
  sku_name            = var.redis_sku
  enable_non_ssl_port = false
  minimum_tls_version = "1.2"
  tags                = var.tags

  redis_configuration {
    maxmemory_policy = "allkeys-lru"
  }
}

resource "azurerm_key_vault_secret" "redis_url" {
  name         = "redis-url"
  value        = "rediss://:${azurerm_redis_cache.main.primary_access_key}@${azurerm_redis_cache.main.hostname}:${azurerm_redis_cache.main.ssl_port}"
  key_vault_id = var.key_vault_id
}

# -------- Service Bus Standard (equivalente ao SQS) --------

resource "azurerm_servicebus_namespace" "main" {
  name                = "sb-${var.prefix}"
  location            = var.location
  resource_group_name = var.resource_group_name
  sku                 = "Standard" # Fix: Standard suporta dead-letter queue
  tags                = var.tags
}

resource "azurerm_servicebus_queue" "evaluation_events" {
  name         = "evaluation-events"
  namespace_id = azurerm_servicebus_namespace.main.id

  max_delivery_count                    = 5        # Fix: reduzido de 10 para evitar spam
  lock_duration                         = "PT1M"   # Fix: 1 minuto (era 30s)
  dead_lettering_on_message_expiration  = true     # Fix: Standard permite dead-letter
  max_size_in_megabytes                 = 1024
}

resource "azurerm_key_vault_secret" "servicebus_conn" {
  name         = "servicebus-connection-string"
  value        = azurerm_servicebus_namespace.main.default_primary_connection_string
  key_vault_id = var.key_vault_id
}

# -------- Cosmos DB Table API (equivalente ao DynamoDB) --------

resource "azurerm_cosmosdb_account" "main" {
  name                = "cosmos-${var.prefix}"
  location            = var.location
  resource_group_name = var.resource_group_name
  offer_type          = "Standard"
  kind                = "GlobalDocumentDB"
  tags                = var.tags

  consistency_policy {
    consistency_level = "Session"
  }

  geo_location {
    location          = var.location
    failover_priority = 0
  }

  capabilities {
    name = "EnableTable"
  }
}

resource "azurerm_cosmosdb_table" "evaluation_events" {
  name                = "ToggleMasterAnalytics"
  resource_group_name = var.resource_group_name
  account_name        = azurerm_cosmosdb_account.main.name

  autoscale_settings {
    max_throughput = 4000 # autoscale 400-4000 RU
  }
}

resource "azurerm_key_vault_secret" "cosmosdb_conn" {
  name         = "cosmosdb-connection-string"
  value        = "DefaultEndpointsProtocol=https;AccountName=${azurerm_cosmosdb_account.main.name};AccountKey=${azurerm_cosmosdb_account.main.primary_key};TableEndpoint=https://${azurerm_cosmosdb_account.main.name}.table.cosmos.azure.com:443/;"
  key_vault_id = var.key_vault_id
}
