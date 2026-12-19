# vcenter credentials
vsphere_user     = "administrator@vsphere.local"
vsphere_password = "YOUR_PASSWORD_HERE"
vsphere_server   = "YOUR_VCENTER_IP_HERE"
vsphere_datacenter = "YOUR_VSPHERE_DATACENTER_NAME_HERE"
vsphere_datastore     = "VM_DATASTORE_NAME_HERE"
vsphere_iso_datastore = "DATASTORE_HOLDING_VSA_ISO_HERE"
vsphere_cluster    = "YOUR_VSPHERE_CLUSTER_NAME_HERE"
vsphere_network    = "YOUR_VSPHERE_NETWORK_HERE"

host_name         = "vsa"
host_vm_folder    = "VM_FOLDER_NAME_HERE"
host_cpu          = "8"
host_ram_mb       = "20480"
host_disk_gb      = "240"
host_data_disk_gb = "240"
host_mac          = "00:50:56:00:10:10"

# Veeam Software Appliance ISO already uploaded to the ISO datastore
veeam_iso_path = "iso/VeeamSoftwareAppliance_13.2.0.193_20261127.iso"