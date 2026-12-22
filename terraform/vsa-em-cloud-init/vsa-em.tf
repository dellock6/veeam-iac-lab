terraform {
  required_version = ">= 1.4"
  required_providers {
    vsphere = {
      source = "hashicorp/vsphere"
    }
    local = {
      source = "hashicorp/local"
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

# The network-config is generated from a template, once vCenter has assigned
# a MAC address to the VM.
resource "local_file" "network_config" {
  filename = "${path.module}/seed/network-config"
  content = templatefile("${path.module}/seed/network-config.tftpl", {
    mac = vsphere_virtual_machine.em.network_interface[0].mac_address
  })

  lifecycle {
    precondition {
      condition     = vsphere_virtual_machine.em.network_interface[0].mac_address != ""
      error_message = "vCenter has not assigned a MAC address to the VM yet."
    }
  }
}

# The seed ISO is built by xorriso from the files in the seed/ folder.
# It is rebuilt whenever one of them changes.
resource "terraform_data" "seed_iso" {
  triggers_replace = [
    filemd5("${path.module}/seed/veeam-em-autoinstall.json"),
    filemd5("${path.module}/seed/user-data"),
    filemd5("${path.module}/seed/meta-data"),
    local_file.network_config.content_md5,
  ]

  provisioner "local-exec" {
    working_dir = "${path.module}/seed"
    command     = "xorriso -as mkisofs -output ../seed.iso -volid cidata -joliet -rock veeam-em-autoinstall.json user-data meta-data network-config"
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

resource "vsphere_virtual_machine" "em" {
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
    network_id = data.vsphere_network.network.id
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

  # Two empty CD-ROM drives: the ISOs are attached after the MAC address is known
  cdrom {
    client_device = true
  }

  cdrom {
    client_device = true
  }

  lifecycle {
    ignore_changes = [cdrom]
  }
}

resource "terraform_data" "attach_and_reset" {
  triggers_replace = [
    vsphere_virtual_machine.em.id,
    vsphere_file.seed.id,
  ]

  # Values for the destroy-time provisioner, which can only reference "self"
  input = {
    vm       = var.host_name
    url      = var.vsphere_server
    user     = var.vsphere_user
    password = var.vsphere_password
  }

  # Attaches the Veeam ISO and the seed ISO to the two CD-ROM drives, then resets the VM
  provisioner "local-exec" {
    environment = {
      GOVC_URL      = var.vsphere_server
      GOVC_USERNAME = var.vsphere_user
      GOVC_PASSWORD = var.vsphere_password
      GOVC_INSECURE = "1"
    }

    command = <<-EOT
      set -e
      set -- $(govc device.ls -vm ${var.host_name} | awk '/^cdrom-/{print $1}')
      govc device.cdrom.insert -vm ${var.host_name} -device $1 -ds ${var.vsphere_iso_datastore} ${var.veeam_iso_path}
      govc device.cdrom.insert -vm ${var.host_name} -device $2 -ds ${var.vsphere_iso_datastore} ${vsphere_file.seed.destination_file}
      govc device.connect -vm ${var.host_name} $1
      govc device.connect -vm ${var.host_name} $2
      govc vm.power -reset ${var.host_name}
    EOT
  }

  # Before the seed ISO is deleted, power off the VM: vSphere locks a file attached to a running VM
  provisioner "local-exec" {
    when       = destroy
    on_failure = continue

    environment = {
      GOVC_URL      = self.input.url
      GOVC_USERNAME = self.input.user
      GOVC_PASSWORD = self.input.password
      GOVC_INSECURE = "1"
    }

    command = "govc vm.power -off -force ${self.input.vm}"
  }
}