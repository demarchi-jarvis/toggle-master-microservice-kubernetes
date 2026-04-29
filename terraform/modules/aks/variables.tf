variable "prefix"              { type = string }
variable "location"            { type = string }
variable "resource_group_name" { type = string }
variable "tags"                { type = map(string) }
variable "vm_size"             { type = string; default = "Standard_B2s" }
variable "min_count"           { type = number; default = 1 }
variable "max_count"           { type = number; default = 4 }
variable "aks_subnet_id"       { type = string }
variable "acr_id"              { type = string }
variable "log_analytics_workspace_id" { type = string }
