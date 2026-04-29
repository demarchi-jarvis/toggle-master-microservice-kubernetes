variable "prefix"              { type = string }
variable "location"            { type = string }
variable "resource_group_name" { type = string }
variable "tags"                { type = map(string) }
variable "admin_user"          { type = string }
variable "admin_password"      { type = string; sensitive = true }
variable "sku"                 { type = string; default = "B_Standard_B1ms" }
variable "key_vault_id"        { type = string }
