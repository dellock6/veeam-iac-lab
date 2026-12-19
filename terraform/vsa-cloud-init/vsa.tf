terraform {
  required_version = ">= 1.4"
  required_providers {
    vsphere = {
      source = "hashicorp/vsphere"
    }
  }
}

provider "vsphere" {
  user                 = var.vsphere_user
  password             = var.vsphere_password
  vsphere_server       = var.vsphere_server
  allow_unverified_ssl = true
}

data "vsphere_datacenter" "dc" {
  name = var.vsphere_datacenter
}

# Datastore for the VM disks
data "vsphere_datastore" "datastore" {
  name          = var.vsphere_datastore
  datacenter_id = data.vsphere_datacenter.dc.id
}

# Datastore holding the ISO files (Veeam appliance ISO and seed ISO)
data "vsphere_datastore" "iso" {
  name          = var.vsphere_iso_datastore
  datacenter_id = data.vsphere_datacenter.dc.id
}

data "vsphere_compute_cluster" "cluster" {
  count         = var.vsphere_cluster == "" ? 0 : 1
  name          = var.vsphere_cluster
  datacenter_id = data.vsphere_datacenter.dc.id
}

data "vsphere_host" "esxihost" {
  count = var.vsphere_cluster == "" ? 1 : 0
  # name not needed if there is only 1 esxi host
  datacenter_id = data.vsphere_datacenter.dc.id
}

data "vsphere_network" "network" {
  name          = var.vsphere_network
  datacenter_id = data.vsphere_datacenter.dc.id
}

# The seed ISO is built by xorriso from the files in the seed/ folder.
# It is rebuilt whenever one of them changes.
resource "terraform_data" "seed_iso" {
  triggers_replace = [
    filemd5("${path.module}/seed/veeam-vsa-autoinstall.json"),
    filemd5("${path.module}/seed/user-data"),
    filemd5("${path.module}/seed/meta-data"),
    filemd5("${path.module}/seed/network-config"),
  ]

  provisioner "local-exec" {
    working_dir = "${path.module}/seed"
    command     = "xorriso -as mkisofs -output ../seed.iso -volid cidata -joliet -rock veeam-vbr-autoinstall.json user-data meta-data network-config"
  }
}

resource "vsphere_file" "seed" {
  datacenter         = var.vsphere_datacenter
  datastore          = var.vsphere_iso_datastore
  source_file        = "${path.module}/seed.iso"
  destination_file   = "iso/${var.host_name}seed.iso"
  create_directories = true

  depends_on = [terraform_data.seed_iso]

  lifecycle {
    replace_triggered_by = [terraform_data.seed_iso]
  }
}

resource "vsphere_virtual_machine" "vsa" {
  name             = var.host_name
  resource_pool_id = var.vsphere_cluster == "" ? data.vsphere_host.esxihost[0].resource_pool_id : data.vsphere_compute_cluster.cluster[0].resource_pool_id
  datastore_id     = data.vsphere_datastore.datastore.id
  folder           = var.host_vm_folder

  num_cpus = var.host_cpu
  memory   = var.host_ram_mb
  guest_id = "rhel9_64Guest"
  firmware = "efi"

  wait_for_guest_net_timeout = 0

  network_interface {
    network_id     = data.vsphere_network.network.id
    use_static_mac = true
    mac_address    = var.host_mac
  }

  # Disk 1: system, Disk 2: backups
  disk {
    label            = "disk0"
    unit_number      = 0
    size             = var.host_disk_gb
    thin_provisioned = true
  }

  disk {
    label            = "disk1"
    unit_number      = 1
    size             = var.host_data_disk_gb
    thin_provisioned = true
  }

  # First CD-ROM: Veeam appliance ISO (boot media)
  cdrom {
    datastore_id = data.vsphere_datastore.iso.id
    path         = var.veeam_iso_path
  }

  # Second CD-ROM: cidata seed
  cdrom {
    datastore_id = data.vsphere_datastore.iso.id
    path         = vsphere_file.seed.destination_file
  }
}