resource_group_name = "TF-from-JSON-files-in-Azure" # Azure RG names cannot contain spaces

name              = "ERD-1"
location          = "southafricanorth"
peering_location  = "AfricaDataCentres-Johannesburg-JHB1ADC"
bandwidth_in_gbps = 10
encapsulation     = "Dot1Q"
billing_type      = "MeteredData"

tags_by_resource = {}
# Example:
# tags_by_resource = {
#   "Microsoft.Network/expressRoutePorts" = {
#     environment = "prod"
#   }
# }
