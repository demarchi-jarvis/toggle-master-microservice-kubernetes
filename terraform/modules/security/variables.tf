variable "prefix"              { type = string }
variable "location"            { type = string }
variable "resource_group_name" { type = string }
variable "tags"                { type = map(string) }
variable "tenant_id"           { type = string }
variable "current_object_id"   { type = string }
variable "secrets"             { type = map(string); sensitive = true; default = {} }
