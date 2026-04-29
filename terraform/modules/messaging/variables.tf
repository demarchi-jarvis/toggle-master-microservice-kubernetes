variable "prefix"              { type = string }
variable "location"            { type = string }
variable "resource_group_name" { type = string }
variable "tags"                { type = map(string) }
variable "key_vault_id"        { type = string }
variable "redis_sku"           { type = string; default = "Basic" }
variable "redis_capacity"      { type = number; default = 0 }
