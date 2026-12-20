//
//  FirmwareInstaller.swift
//  ePhone
//
//  Step 4 of the provisioning pipeline: turns extracted firmware into the
//  virtual disks and boot files QEMU needs, then returns a manifest.
//

import Foundation

enum InstallerError: LocalizedError {
    case noPayloadFound(String)
    case bootImageUnreadable(String)
    case manifestWriteFailed(String)
    case diskCreationFailed(String)

    var errorDescription: String? {
        switch self {
        case .noPayloadFound(let detail):
            return "No usable firmware payload was found. \(detail)"
        case .bootImageUnreadable(let detail):
            return "The Android boot image could not be read: \(detail)"
        case .manifestWriteFailed(let detail):
            return "The device manifest was not written: \(detail)"
        case .diskCreationFailed(let detail):
            return "The virtual disk was not created: \(detail)"
        }
    }
}

struct FirmwareInstaller {
    private static let gigabyte: Int64 = 1_073_741_824

    /// Builds all boot assets for the instance and returns its manifest.
    static func install(instance: VirtualPhoneInstance,
                        catalogItem: FirmwareCatalogItem?,
                        directory: URL,
                        extracted: [URL],
                        log: @escaping (String) -> Void) throws -> DeviceManifest {
        try AppPaths.ensureDirectory(directory)

        var allFiles = extracted
        for file in ArchiveExtractor.files(in: directory) where !allFiles.contains(file) {
            allFiles.append(file)
        }

        switch instance.brand {
        case .iphone:
            return try installIPSW(instance: instance,
                                   catalogItem: catalogItem,
                                   directory: directory,
                                   files: allFiles,
                                   log: log)
        case .windowsPhone:
            return try installWindowsPhone(instance: instance,
                                           catalogItem: catalogItem,
                                           directory: directory,
                                           files: allFiles,
                                           log: log)
        case .linux:
            if catalogItem?.id == FirmwareCatalog.ubuntuTouchID {
                return try installUbuntuTouch(instance: instance,
                                              catalogItem: catalogItem,
                                              directory: directory,
                                              files: allFiles,
                                              log: log)
            }
            return try installLinux(instance: instance,
                                    catalogItem: catalogItem,
                                    directory: directory,
                                    files: allFiles,
                                    log: log)
        case .quantumOS:
            return try installQuantumOS(instance: instance,
                                        catalogItem: catalogItem,
                                        directory: directory,
                                        files: allFiles,
                                        log: log)
        case .huawei:
            if isOpenHarmony(catalogItem: catalogItem, files: allFiles) {
                return try installOpenHarmony(instance: instance,
                                              catalogItem: catalogItem,
                                              directory: directory,
                                              files: allFiles,
                                              log: log)
            }
            return try installAndroid(instance: instance,
                                      catalogItem: catalogItem,
                                      directory: directory,
                                      files: allFiles,
                                      log: log)
        case .palm, .alcatel, .blackberry:
            return try installPlainFiles(instance: instance,
                                         catalogItem: catalogItem,
                                         directory: directory,
                                         log: log)
        case .android, .xiaomi, .samsung, .amazon, .oneplus, .oppo, .tecno, .infinix:
            return try installAndroid(instance: instance,
                                      catalogItem: catalogItem,
                                      directory: directory,
                                      files: allFiles,
                                      log: log)
        }
    }

    // MARK: - OpenHarmony

    /// True for the OpenHarmony QEMU package. The catalogue id marks the
    /// preset; the file-name check also lets a local tar.gz import use the
    /// same path.
    private static func isOpenHarmony(catalogItem: FirmwareCatalogItem?, files: [URL]) -> Bool {
        if catalogItem?.id == FirmwareCatalog.openHarmonyID {
            return true
        }
        let names = Set(files.map { $0.lastPathComponent.lowercased() })
        return names.contains("sys_prod.img") && names.contains("updater.img") && names.contains("ramdisk.img")
    }

    /// Installs the OpenHarmony 7.0 arm64 QEMU phone package from
    /// harmony-contrib/ohos-qemu. The layout matches the upstream
    /// vendor/ohemu qemu_profile.json: Image + ramdisk.img are loaded with
    /// -kernel and -initrd, and six raw disks attach in the order updater,
    /// system, vendor, sys_prod, chip_prod, userdata. Linux names the virtio
    /// block devices in reverse attach order, which gives the /dev/block/vda
    /// to vde mapping in the kernel command line below.
    private static func installOpenHarmony(instance: VirtualPhoneInstance,
                                           catalogItem: FirmwareCatalogItem?,
                                           directory: URL,
                                           files: [URL],
                                           log: (String) -> Void) throws -> DeviceManifest {
        let required = ["Image", "ramdisk.img", "updater.img", "system.img",
                        "vendor.img", "sys_prod.img", "chip_prod.img", "userdata.img"]
        var located: [String: URL] = [:]
        for name in required {
            guard let file = files.first(where: { $0.lastPathComponent.lowercased() == name.lowercased() }) else {
                throw InstallerError.noPayloadFound("The OpenHarmony package is missing \(name). Use the full upstream arm64 phone tar.gz.")
            }
            located[name] = file
        }

        func adopt(_ source: URL, as name: String) throws {
            let destination = directory.appendingPathComponent(name)
            if source.standardizedFileURL == destination.standardizedFileURL {
                return
            }
            if FileManager.default.fileExists(atPath: destination.path) {
                try FileManager.default.removeItem(at: destination)
            }
            do {
                // Move, not copy: the six images are several gigabytes.
                try FileManager.default.moveItem(at: source, to: destination)
            } catch {
                try FileManager.default.copyItem(at: source, to: destination)
                try? FileManager.default.removeItem(at: source)
            }
        }

        for name in required {
            guard let source = located[name] else { continue }
            try adopt(source, as: name)
            log("OpenHarmony disk: \(name)")
        }

        let bootArguments = "default_boot_device=a003e00.virtio_mmio sn=ephone0001 ip=dhcp loglevel=4 console=ttyAMA0,115200 init=/bin/init ohos.boot.hardware=virt root=/dev/ram0 rw ohos.required_mount.system=/dev/block/vde@/usr@ext4@ro,barrier=1@wait,required ohos.required_mount.vendor=/dev/block/vdd@/vendor@ext4@ro,barrier=1@wait,required ohos.required_mount.sys_prod=/dev/block/vdc@/sys_prod@ext4@rw,barrier=1@wait,required ohos.required_mount.chip_prod=/dev/block/vdb@/chip_prod@ext4@rw,barrier=1@wait,required ohos.required_mount.data=/dev/block/vda@/data@ext4@nosuid,nodev,noatime,barrier=1,data=ordered,noauto_da_alloc@wait,reservedsize=104857600"

        let extraDisks = [
            ManifestDisk(file: "system.img", serial: "system"),
            ManifestDisk(file: "vendor.img", serial: "vendor"),
            ManifestDisk(file: "sys_prod.img", serial: "sys_prod"),
            ManifestDisk(file: "chip_prod.img", serial: "chip_prod"),
            ManifestDisk(file: "userdata.img", serial: "userdata", readOnly: false)
        ]

        var notes = [
            "OpenHarmony 7.0 arm64 phone image from harmony-contrib/ohos-qemu. ePhone checks its SHA-256 and uses its own kernel, ramdisk and six disks.",
            "The VM boots with the upstream TCG recipe: virt machine, cortex-a57, 4 cores, user-mode network, virtio-gpu and PCI tablet and keyboard.",
            "Upstream warns that TCG can be too slow for a reliable standard-system boot. The ePhone core is an interpreter, which is slower than TCG. No OpenHarmony phone boot has been seen yet.",
            "The userdata image is the data disk. The storage slider does not resize it."
        ]
        if instance.brand != .huawei {
            notes.insert("This preset targets the Mate body. The guest system is OpenHarmony, not HarmonyOS.", at: 0)
        }
        if catalogItem == nil {
            notes.insert("Local OpenHarmony import detected from the package files.", at: 0)
        }
        log("OpenHarmony: Image, ramdisk.img and six raw disks are ready.")

        return DeviceManifest(primaryDisk: "updater.img",
                              userDataDisk: nil,
                              snapshotDisk: "userdata.img",
                              kernel: "Image",
                              ramdisk: "ramdisk.img",
                              bios: nil,
                              extraDisks: extraDisks,
                              guestProfile: "openharmony",
                              bootArguments: bootArguments,
                              machine: "virt",
                              cpu: "cortex-a57",
                              extraQEMUArgs: [],
                              displayWidth: 720,
                              displayHeight: 1280,
                              notes: notes,
                              installedAt: Date())
    }

    // MARK: - Android / HyperOS / One UI / Fire OS / OpenHarmony

    private static func installAndroid(instance: VirtualPhoneInstance,
                                       catalogItem: FirmwareCatalogItem?,
                                       directory: URL,
                                       files: [URL],
                                                                               log: (String) -> Void) throws -> DeviceManifest {
        // A ready QEMU Android VM (the LineageOS builds) ships two qcow2 disks
        // and a UEFI variable store instead of a system image and boot.img.
        let hasVMData = files.contains { $0.lastPathComponent.lowercased() == "vdb.qcow2" }
        let hasVMVars = files.contains { $0.lastPathComponent.lowercased() == "efi_vars.fd" }
        if let vda = files.first(where: { $0.lastPathComponent.lowercased() == "vda.qcow2" }),
           hasVMData, hasVMVars {
            return try installAndroidVM(instance: instance,
                                       catalogItem: catalogItem,
                                       directory: directory,
                                       files: files,
                                       vda: vda,
                                       log: log)
        }

        let payloadExtensions = ["img", "bin", "raw", "iso"]
        guard let payload = largest(files,
                                    extensions: payloadExtensions,
                                    excludingNames: ["boot.img", "kernel", "ramdisk.img"]) else {
            throw InstallerError.noPayloadFound("The archive does not contain an .img or .bin system image.")
        }
        log("System payload: \(payload.lastPathComponent)")

        let systemDestination = directory.appendingPathComponent("system.img")
        if payload.standardizedFileURL != systemDestination.standardizedFileURL {
            if FileManager.default.fileExists(atPath: systemDestination.path) {
                try FileManager.default.removeItem(at: systemDestination)
            }
            try FileManager.default.copyItem(at: payload, to: systemDestination)
            log("Copied the system image to system.img")
            try? FileManager.default.removeItem(at: payload)
        }

        if AndroidSparseImage.isSparse(systemDestination) {
            log("The system image is sparse. Converting it to raw...")
            let rawTemporary = directory.appendingPathComponent("system-raw.img")
            try AndroidSparseImage.convert(systemDestination, to: rawTemporary)
            try FileManager.default.removeItem(at: systemDestination)
            try FileManager.default.moveItem(at: rawTemporary, to: systemDestination)
            log("Sparse image converted to raw.")
        }

        var kernelName: String?
        var ramdiskName: String?
        var bootArguments: String?

        if let bootImageURL = files.first(where: {
            $0.lastPathComponent.lowercased().contains("boot") && $0.pathExtension.lowercased() == "img"
        }), let bootImage = try? AndroidBootImage.parse(contentsOf: bootImageURL) {
            let kernelURL = directory.appendingPathComponent("kernel")
            let ramdiskURL = directory.appendingPathComponent("ramdisk.img")
            try bootImage.kernel.write(to: kernelURL, options: .atomic)
            if !bootImage.ramdisk.isEmpty {
                try bootImage.ramdisk.write(to: ramdiskURL, options: .atomic)
                ramdiskName = "ramdisk.img"
            }
            kernelName = "kernel"
            bootArguments = bootImage.commandLine
            log("Extracted kernel and ramdisk from \(bootImageURL.lastPathComponent).")
        } else {
            if let kernel = files.first(where: {
                let name = $0.lastPathComponent.lowercased()
                return name == "kernel" || name.hasPrefix("kernel") || name == "image.gz" || name == "image"
            }) {
                let destination = directory.appendingPathComponent("kernel")
                if kernel.standardizedFileURL != destination.standardizedFileURL {
                    try? FileManager.default.copyItem(at: kernel, to: destination)
                }
                kernelName = "kernel"
                log("Using the kernel file from the archive.")
            }
            if let ramdisk = files.first(where: {
                let name = $0.lastPathComponent.lowercased()
                return name == "ramdisk.img" || name.hasPrefix("ramdisk") || name == "initrd.img"
            }) {
                let destination = directory.appendingPathComponent("ramdisk.img")
                if ramdisk.standardizedFileURL != destination.standardizedFileURL {
                    try? FileManager.default.copyItem(at: ramdisk, to: destination)
                }
                ramdiskName = "ramdisk.img"
                log("Using the ramdisk from the archive.")
            }
        }

        let userDataURL = directory.appendingPathComponent("userdata.qcow2")
        let userDataSize = Int64(max(instance.storageGB, 2)) * gigabyte
        try DiskImageFactory.createQCOW2Disk(at: userDataURL, virtualSizeBytes: userDataSize)
        log("Created userdata.qcow2 (\(instance.storageGB) GB virtual).")

        var notes: [String] = []
        if kernelName == nil {
            notes.append("No boot.img, kernel or ramdisk was found. QEMU boots the disk directly; add a Treble boot image for the full Android boot chain.")
        }
        if bootArguments == nil {
            bootArguments = "console=ttyAMA0 androidboot.hardware=ranchu androidboot.selinux=permissive"
        }

        let manifest = DeviceManifest(primaryDisk: "system.img",
                                      userDataDisk: "userdata.qcow2",
                                      snapshotDisk: "userdata.qcow2",
                                      kernel: kernelName,
                                      ramdisk: ramdiskName,
                                      bios: nil,
                                      bootArguments: bootArguments,
                                      machine: instance.brand.qemuMachine,
                                      cpu: instance.brand.architecture.defaultCPU,
                                      extraQEMUArgs: catalogItem?.qemuArgs ?? [],
                                      displayWidth: Int(instance.brand.defaultDisplaySize.width),
                                      displayHeight: Int(instance.brand.defaultDisplaySize.height),
                                      notes: notes,
                                      installedAt: Date())
        return manifest
    }

    /// Installs a QEMU-ready Android VM: two VirtIO disks, a writable UEFI
    /// variable store and the bundled UEFI code. The image carries its own
    /// kernel, so there is no boot.img and no kernel argument line.
    private static func installAndroidVM(instance: VirtualPhoneInstance,
                                         catalogItem: FirmwareCatalogItem?,
                                         directory: URL,
                                         files: [URL],
                                         vda: URL,
                                         log: (String) -> Void) throws -> DeviceManifest {
        guard let vdb = files.first(where: { $0.lastPathComponent.lowercased() == "vdb.qcow2" }) else {
            throw InstallerError.noPayloadFound("The Android VM has vda.qcow2 but no vdb.qcow2 data disk.")
        }
        guard let varsSource = files.first(where: { $0.lastPathComponent.lowercased() == "efi_vars.fd" }) else {
            throw InstallerError.noPayloadFound("The Android VM has no efi_vars.fd UEFI variable store.")
        }

        func adopt(_ source: URL, as name: String) throws -> String {
            let destination = directory.appendingPathComponent(name)
            if source.standardizedFileURL != destination.standardizedFileURL {
                if FileManager.default.fileExists(atPath: destination.path) {
                    try FileManager.default.removeItem(at: destination)
                }
                // Move, not copy: the disks are gigabytes.
                try FileManager.default.moveItem(at: source, to: destination)
            }
            guard FileManager.default.fileExists(atPath: destination.path) else {
                throw InstallerError.noPayloadFound("The Android \(name) file is missing after extraction.")
            }
            return name
        }

        let primaryDisk = try adopt(vda, as: "vda.qcow2")
        let userDataDisk = try adopt(vdb, as: "vdb.qcow2")
        let firmwareVars = try adopt(varsSource, as: "efi_vars.fd")

        guard let firmware = Bundle.main.url(forResource: "edk2-aarch64-code", withExtension: "fd") else {
            throw InstallerError.noPayloadFound("The UEFI firmware is missing. Reinstall the app with the QEMU core.")
        }
        let firmwareDestination = directory.appendingPathComponent("edk2-aarch64-code.fd")
        if !FileManager.default.fileExists(atPath: firmwareDestination.path) {
            try FileManager.default.copyItem(at: firmware, to: firmwareDestination)
        }

        var notes = [
            "LineageOS 24 for QEMU starts from the bundled UEFI firmware. No Google apps are included.",
            "A full boot has not been seen on a device yet. The first boot can take many minutes with the interpreter core.",
            "The image's own data disk is used; the storage setting does not resize it."
        ]
        switch instance.brand {
        case .samsung, .xiaomi, .huawei, .amazon, .oneplus, .oppo, .tecno, .infinix:
            notes.insert("This free LineageOS image is the Pixel preset's image. The \(instance.brand.displayName) tile does not offer it as a preset.", at: 0)
        default:
            break
        }
        log("Android VM: \(primaryDisk), \(userDataDisk), \(firmwareVars).")
        log("Attached the bundled UEFI firmware.")

        return DeviceManifest(primaryDisk: primaryDisk,
                              userDataDisk: userDataDisk,
                              snapshotDisk: nil,
                              kernel: nil,
                              ramdisk: nil,
                              bios: "edk2-aarch64-code.fd",
                              firmwareVars: firmwareVars,
                              bootArguments: nil,
                              machine: "virt",
                              cpu: "max,pauth-impdef=on",
                              extraQEMUArgs: catalogItem?.qemuArgs ?? [],
                              displayWidth: Int(instance.brand.defaultDisplaySize.width),
                              displayHeight: Int(instance.brand.defaultDisplaySize.height),
                              notes: notes,
                              installedAt: Date())
    }

    // MARK: - QuantumOS

    /// Installs the project's own QuantumOS image: a Debian arm64 Linux 6.1
    /// EFI-stub kernel, a BusyBox initramfs and a 512 MB ext4 root disk. The
    /// bundled UEFI firmware loads the kernel and initramfs, and the shell,
    /// apps and local store come from the root disk. There is no data disk:
    /// /home lives on the root disk.
    private static func installQuantumOS(instance: VirtualPhoneInstance,
                                         catalogItem: FirmwareCatalogItem?,
                                         directory: URL,
                                         files: [URL],
                                         log: (String) -> Void) throws -> DeviceManifest {
        guard let kernelSource = files.first(where: {
            let name = $0.lastPathComponent.lowercased()
            return name == "image" || name.hasPrefix("vmlinuz")
        }) else {
            throw InstallerError.noPayloadFound("The QuantumOS package is missing Image (the kernel). Use the QuantumOS 1.0 ZIP.")
        }
        guard let initrdSource = files.first(where: {
            let name = $0.lastPathComponent.lowercased()
            return name.hasPrefix("initrd") || name.hasPrefix("initramfs")
        }) else {
            throw InstallerError.noPayloadFound("The QuantumOS package is missing initrd.img.")
        }
        guard let payload = files.first(where: { $0.lastPathComponent.lowercased() == "system.img" })
            ?? largest(files, extensions: ["img", "raw", "qcow2"], excludingNames: ["initrd.img", "initramfs.img"]) else {
            throw InstallerError.noPayloadFound("The QuantumOS package is missing system.img.")
        }

        func adopt(_ source: URL, to name: String, move: Bool) throws {
            let destination = directory.appendingPathComponent(name)
            if source.standardizedFileURL == destination.standardizedFileURL {
                return
            }
            if FileManager.default.fileExists(atPath: destination.path) {
                try FileManager.default.removeItem(at: destination)
            }
            if move {
                try FileManager.default.moveItem(at: source, to: destination)
            } else {
                try FileManager.default.copyItem(at: source, to: destination)
            }
        }

        try adopt(kernelSource, to: "kernel", move: false)
        try adopt(initrdSource, to: "initrd.img", move: false)
        try adopt(payload, to: "system.img", move: true)
        log("QuantumOS: kernel, initrd.img and system.img are ready.")

        guard let firmware = Bundle.main.url(forResource: "edk2-aarch64-code", withExtension: "fd") else {
            throw InstallerError.noPayloadFound("The UEFI firmware is missing. Reinstall the app with the QEMU core.")
        }
        let firmwareDestination = directory.appendingPathComponent("edk2-aarch64-code.fd")
        if !FileManager.default.fileExists(atPath: firmwareDestination.path) {
            try FileManager.default.copyItem(at: firmware, to: firmwareDestination)
        }

        let notes = [
            "QuantumOS 1.0 is the ePhone project's own free phone image (GPL-3.0-or-later). It runs its own shell, built-in apps and local store on a Debian arm64 Linux 6.1 kernel with BusyBox. systemd, X11 and Wayland are not used.",
            "The 512 MB ext4 disk is fixed and holds /home, so notes, the theme and installed add-ons persist. The image uses 2 cores. RAM is set by the guest RAM slider between 512 MB and 2 GB.",
            "The kernel file (kernel) and initramfs (initrd.img) are normal files in the device folder. Replace them or rebuild the image from QuantumOS/ in the ePhone repository to change the kernel or anything else. There is no locked bootloader.",
            "CI booted this image in QEMU and checked the Home screen, built-in apps and touch input. An iPhone boot has not been observed yet. The ePhone core is an interpreter, so the first boot is slow."
        ]
        log("QuantumOS: attached the EFI-stub kernel, initramfs, root disk and UEFI firmware.")

        return DeviceManifest(primaryDisk: "system.img",
                              userDataDisk: nil,
                              snapshotDisk: nil,
                              kernel: "kernel",
                              ramdisk: "initrd.img",
                              bios: "edk2-aarch64-code.fd",
                              guestProfile: "quantumos",
                              bootArguments: "root=/dev/vda rw console=ttyAMA0 loglevel=3",
                              machine: "virt",
                              cpu: "cortex-a57",
                              extraQEMUArgs: catalogItem?.qemuArgs ?? [],
                              displayWidth: 480,
                              displayHeight: 1040,
                              notes: notes,
                              installedAt: Date())
    }

    // MARK: - Ubuntu Touch (plain files)

    /// Installs the UBports Ubuntu Touch PinePhone update as plain files.
    /// The rootfs and device tar.xz are unpacked into ubuntutouch/system and
    /// ubuntutouch/partitions. Nothing is wrapped: the kernel, the disks and
    /// every system file stay normal files the user can change, and the
    /// image includes the OpenStore for apps.
    private static func installUbuntuTouch(instance: VirtualPhoneInstance,
                                           catalogItem: FirmwareCatalogItem?,
                                           directory: URL,
                                           files: [URL],
                                           log: (String) -> Void) throws -> DeviceManifest {
        let root = directory.appendingPathComponent("ubuntutouch")
        let systemDir = root.appendingPathComponent("system")
        let partitionsDir = root.appendingPathComponent("partitions")
        guard FileManager.default.fileExists(atPath: systemDir.path) else {
            throw InstallerError.noPayloadFound("The Ubuntu Touch rootfs was not unpacked. Expected ubuntutouch/system with plain files.")
        }
        let plainCount = ArchiveExtractor.files(in: root).count
        log("Ubuntu Touch: \(plainCount) plain file(s) under ubuntutouch/.")
        let notes = [
            "Ubuntu Touch by UBports for the PinePhone (16.04, arm64), from UBports' own system-image server. ePhone checks the SHA-256 of the rootfs, the device package and the keyring before unpacking them.",
            "Everything is a plain file you can change: ubuntutouch/system holds the root filesystem and ubuntutouch/partitions holds the PinePhone boot images (boot.img, recovery.img, loader.img, scr.img, persist.img). There is no locked wrapper.",
            "Ubuntu Touch includes the OpenStore for installing apps, and standard Linux tools and system files stay editable.",
            (partitionsDir.path.isEmpty ? "" : "No boot in ePhone yet. The PinePhone kernel targets the Allwinner A64 phone hardware, not the QEMU virt board, so this image does not start in QEMU virt. ePhone has not booted it. It is experimental and unproven.")
        ]
        return DeviceManifest(primaryDisk: "ubuntutouch/system",
                              userDataDisk: nil,
                              snapshotDisk: nil,
                              kernel: nil,
                              ramdisk: nil,
                              bios: nil,
                              guestProfile: "ubuntutouch",
                              bootArguments: nil,
                              machine: "virt",
                              cpu: "cortex-a57",
                              extraQEMUArgs: catalogItem?.qemuArgs ?? [],
                              displayWidth: 720,
                              displayHeight: 1440,
                              notes: notes,
                              installedAt: Date())
    }

    // MARK: - Plain files (LuneOS, Firefox OS, BlackBerry 10)

    /// Installs a preset whose download is a real image unpacked to plain,
    /// editable files (webos/, firefoxos/, blackberry/). No boot is claimed:
    /// the image targets phone or simulator hardware, not QEMU virt.
    private static func installPlainFiles(instance: VirtualPhoneInstance,
                                          catalogItem: FirmwareCatalogItem?,
                                          directory: URL,
                                          log: (String) -> Void) throws -> DeviceManifest {
        let folder = catalogItem?.plainFolder ?? ""
        let root = folder.isEmpty ? directory : directory.appendingPathComponent(folder)
        guard FileManager.default.fileExists(atPath: root.path) else {
            throw InstallerError.noPayloadFound("The download was not unpacked. Expected plain files under \(folder.isEmpty ? "the device folder" : folder)/.")
        }
        let plain = ArchiveExtractor.files(in: root)
        guard !plain.isEmpty else {
            throw InstallerError.noPayloadFound("The \(folder)/ folder has no files after unpacking.")
        }
        log("\(instance.brand.displayName): \(plain.count) plain file(s) under \(folder)/.")
        let systemName = catalogItem?.guestSystem ?? instance.brand.platformLine
        let notes = [
            "\(systemName) from \(catalogItem?.title ?? instance.brand.displayName). ePhone checks the download checksum before unpacking it.",
            "Everything is a plain file you can change: \(folder)/ holds the unpacked system files. There is no locked wrapper.",
            "No boot in ePhone yet. This image targets its phone hardware (or a VMware-style simulator), not the QEMU virt board, so ePhone has not booted it. Experimental and unproven."
        ]
        return DeviceManifest(primaryDisk: "\(folder)/\(plain.first?.lastPathComponent ?? "")",
                              userDataDisk: nil,
                              snapshotDisk: nil,
                              kernel: nil,
                              ramdisk: nil,
                              bios: nil,
                              guestProfile: "plainfiles",
                              bootArguments: nil,
                              machine: "virt",
                              cpu: "cortex-a57",
                              extraQEMUArgs: catalogItem?.qemuArgs ?? [],
                              displayWidth: 720,
                              displayHeight: 1440,
                              notes: notes,
                              installedAt: Date())
    }

    // MARK: - Linux

    private static func installLinux(instance: VirtualPhoneInstance,
                                     catalogItem: FirmwareCatalogItem?,
                                     directory: URL,
                                     files: [URL],
                                     log: (String) -> Void) throws -> DeviceManifest {
        guard let payload = largest(files,
                                    extensions: ["qcow2", "img", "raw"],
                                    excludingNames: ["userdata.qcow2"]) else {
            throw InstallerError.noPayloadFound("The archive does not contain a .qcow2 or .img Linux disk.")
        }
        log("Linux disk: \(payload.lastPathComponent)")

        // Keep the real format in the file name. QEMU chooses its disk driver
        // from this extension, and a raw .img renamed to .qcow2 will not boot.
        let isQcow2 = payload.pathExtension.lowercased() == "qcow2"
        let diskName = isQcow2 ? "system.qcow2" : "system.img"
        let systemDestination = directory.appendingPathComponent(diskName)
        if payload.standardizedFileURL != systemDestination.standardizedFileURL {
            if FileManager.default.fileExists(atPath: systemDestination.path) {
                try FileManager.default.removeItem(at: systemDestination)
            }
            // Move, do not copy: a 6 GB phone disk should not need a second
            // 6 GB while the installer is still running.
            try FileManager.default.moveItem(at: payload, to: systemDestination)
            log("Moved the Linux disk to \(diskName)")
        }

        // A Linux phone image can bring its own kernel and initramfs. That
        // avoids a bootloader and gets to the phone shell faster.
        let kernelSource = files.first { url in
            let name = url.lastPathComponent.lowercased()
            return name.hasPrefix("vmlinuz") || name == "image" || name.hasPrefix("image-") || name == "kernel"
        }
        let initrdSource = files.first { url in
            let name = url.lastPathComponent.lowercased()
            return name.hasPrefix("initrd") || name.hasPrefix("initramfs")
        }
        if (kernelSource == nil) != (initrdSource == nil) {
            throw InstallerError.noPayloadFound("The Linux image must include both a kernel and an initramfs, or neither for UEFI boot.")
        }

        var kernelName: String?
        var ramdiskName: String?
        var bootArguments: String?
        var biosName: String?
        var notes: [String] = []
        if let kernelSource = kernelSource, let initrdSource = initrdSource {
            let kernelDestination = directory.appendingPathComponent("kernel")
            let initrdDestination = directory.appendingPathComponent("initrd.img")
            if kernelSource.standardizedFileURL != kernelDestination.standardizedFileURL {
                if FileManager.default.fileExists(atPath: kernelDestination.path) {
                    try FileManager.default.removeItem(at: kernelDestination)
                }
                try FileManager.default.copyItem(at: kernelSource, to: kernelDestination)
            }
            if initrdSource.standardizedFileURL != initrdDestination.standardizedFileURL {
                if FileManager.default.fileExists(atPath: initrdDestination.path) {
                    try FileManager.default.removeItem(at: initrdDestination)
                }
                try FileManager.default.copyItem(at: initrdSource, to: initrdDestination)
            }
            kernelName = "kernel"
            ramdiskName = "initrd.img"
            bootArguments = "root=/dev/vda rw console=ttyAMA0 console=tty0"
            // Debian's arm64 vmlinuz is an EFI-stub application. The bundled
            // AAVMF firmware loads it through QEMU's fw_cfg, so the app needs
            // both the BIOS file and the kernel file. No GRUB or disk boot
            // loader sits in this path.
            if let firmware = Bundle.main.url(forResource: "edk2-aarch64-code", withExtension: "fd") {
                let destination = directory.appendingPathComponent("edk2-aarch64-code.fd")
                if !FileManager.default.fileExists(atPath: destination.path) {
                    try FileManager.default.copyItem(at: firmware, to: destination)
                }
                guard FileManager.default.fileExists(atPath: destination.path) else {
                    throw InstallerError.noPayloadFound("The UEFI firmware copy failed. Reinstall the app with the QEMU core.")
                }
                biosName = "edk2-aarch64-code.fd"
                notes.append("The EFI-stub kernel is loaded by the bundled UEFI firmware. No GRUB or boot menu is used.")
                notes.append("The app adds a QEMU user-mode network card (guest 10.0.2.15, host 10.0.2.2). Network setup inside the hosted image is not verified until it is rebuilt with the NetworkManager keyfile.")
                log("Attached the Linux kernel, initramfs and UEFI firmware.")
            } else {
                throw InstallerError.noPayloadFound("The UEFI firmware is missing. Reinstall the app with the QEMU core.")
            }
        } else {
            // UEFI firmware ships inside the app, next to the QEMU core.
            if let firmware = Bundle.main.url(forResource: "edk2-aarch64-code", withExtension: "fd") {
                let destination = directory.appendingPathComponent("edk2-aarch64-code.fd")
                if !FileManager.default.fileExists(atPath: destination.path) {
                    try FileManager.default.copyItem(at: firmware, to: destination)
                }
                if FileManager.default.fileExists(atPath: destination.path) {
                    biosName = "edk2-aarch64-code.fd"
                    notes.append("Debian boots through UEFI. The first boot can take several minutes with the interpreter core.")
                    log("Attached the UEFI firmware.")
                } else {
                    throw InstallerError.noPayloadFound("The UEFI firmware copy failed. Reinstall the app with the QEMU core.")
                }
            } else {
                throw InstallerError.noPayloadFound("The UEFI firmware is missing. Reinstall the app with the QEMU core.")
            }
        }

        let userDataURL = directory.appendingPathComponent("userdata.qcow2")
        let userDataSize = Int64(max(instance.storageGB, 1)) * gigabyte
        try DiskImageFactory.createQCOW2Disk(at: userDataURL, virtualSizeBytes: userDataSize)
        log("Created userdata.qcow2 (\(instance.storageGB) GB virtual).")

        return DeviceManifest(primaryDisk: diskName,
                              userDataDisk: "userdata.qcow2",
                              snapshotDisk: "userdata.qcow2",
                              kernel: kernelName,
                              ramdisk: ramdiskName,
                              bios: biosName,
                              bootArguments: bootArguments,
                              machine: instance.brand.qemuMachine,
                              cpu: instance.brand.architecture.defaultCPU,
                              extraQEMUArgs: catalogItem?.qemuArgs ?? [],
                              displayWidth: 720,
                              displayHeight: 1280,
                              notes: notes,
                              installedAt: Date())
    }

    // MARK: - iPhone

    private static func installIPSW(instance: VirtualPhoneInstance,
                                    catalogItem: FirmwareCatalogItem?,
                                    directory: URL,
                                    files: [URL],
                                    log: (String) -> Void) throws -> DeviceManifest {
        let plan = try buildRestorePlan(directory: directory, files: files, log: log)

        let nandURL = directory.appendingPathComponent("nand.img")
        let nandSize = Int64(max(instance.storageGB, 4)) * gigabyte
        try DiskImageFactory.createSparseRawDisk(at: nandURL, sizeBytes: nandSize)
        log("Created nand.img (\(instance.storageGB) GB sparse NAND).")

        var notes = ["The IPSW restore plan is not a bootable NAND. A real IPSW restore is required before Boot."]
        notes.append(contentsOf: plan.notes)
        if plan.components["LLB"] == nil {
            notes.append("LLB was not found in the IPSW. Check the BuildManifest paths.")
        }
        if plan.rootFilesystemDMG == nil {
            notes.append("The root filesystem DMG was not found in the IPSW.")
        }

        return DeviceManifest(primaryDisk: "nand.img",
                              userDataDisk: nil,
                              snapshotDisk: nil,
                              kernel: nil,
                              ramdisk: nil,
                              bios: nil,
                              bootArguments: nil,
                              machine: "iPhone",
                              cpu: "arm1176",
                              extraQEMUArgs: catalogItem?.qemuArgs ?? [],
                              displayWidth: Int(instance.brand.defaultDisplaySize.width),
                              displayHeight: Int(instance.brand.defaultDisplaySize.height),
                              notes: notes,
                              installedAt: Date())
    }

    /// Parses BuildManifest.plist and records the LLB / iBoot / kernelcache / DMG
    /// paths that the qemu-ios restore initializer consumes.
    private static func buildRestorePlan(directory: URL,
                                         files: [URL],
                                         log: (String) -> Void) throws -> IPSWRestorePlan {
        var notes: [String] = []
        let manifestURL = files.first { $0.lastPathComponent == "BuildManifest.plist" }

        var components: [String: String] = [:]
        var identityName: String?
        var manifestRelativePath: String?

        if let manifestURL = manifestURL {
            manifestRelativePath = relativePath(of: manifestURL, in: directory)
            if let data = try? Data(contentsOf: manifestURL),
               let plist = try? PropertyListSerialization.propertyList(from: data,
                                                                       options: [],
                                                                       format: nil),
               let root = plist as? [String: Any] {
                let identities = root["BuildIdentities"] as? [[String: Any]] ?? []
                let identity = identities.first
                identityName = (identity?["Info"] as? [String: Any])?["ProductBuildVersion"] as? String
                if let identityManifest = identity?["Manifest"] as? [String: Any] {
                    for (key, value) in identityManifest {
                        guard let entry = value as? [String: Any],
                              let info = entry["Info"] as? [String: Any],
                              let path = info["Path"] as? String else {
                            continue
                        }
                        if let file = files.first(where: { $0.lastPathComponent == (path as NSString).lastPathComponent }) {
                            components[key] = relativePath(of: file, in: directory)
                        }
                    }
                    log("Read BuildManifest.plist: \(components.count) components mapped.")
                }
            } else {
                notes.append("BuildManifest.plist is present but could not be decoded.")
            }
        } else {
            notes.append("No BuildManifest.plist in the IPSW.")
        }

        let dmg = largest(files, extensions: ["dmg"], excludingNames: [])
        let plan = IPSWRestorePlan(buildManifest: manifestRelativePath,
                                   identity: identityName,
                                   components: components,
                                   rootFilesystemDMG: dmg.flatMap { relativePath(of: $0, in: directory) },
                                   notes: notes,
                                   generatedAt: Date())

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(plan)
        try data.write(to: directory.appendingPathComponent("restore-plan.json"), options: .atomic)
        log("Wrote restore-plan.json (LLB / iBoot / kernelcache / DMG).")
        return plan
    }

    // MARK: - Windows Phone

    private static func installWindowsPhone(instance: VirtualPhoneInstance,
                                            catalogItem: FirmwareCatalogItem?,
                                            directory: URL,
                                            files: [URL],
                                            log: (String) -> Void) throws -> DeviceManifest {
        guard let payload = largest(files, extensions: ["vhd", "vhdx"], excludingNames: []) else {
            throw InstallerError.noPayloadFound("The archive does not contain a .vhd or .vhdx disk. A raw .img is not a Windows disk.")
        }

        let isVHDX = payload.pathExtension.lowercased() == "vhdx"
        let osDiskName = isVHDX ? "os.vhdx" : "os.vhd"
        let osDisk = directory.appendingPathComponent(osDiskName)
        if payload.standardizedFileURL != osDisk.standardizedFileURL {
            if FileManager.default.fileExists(atPath: osDisk.path) {
                try FileManager.default.removeItem(at: osDisk)
            }
            // Move, not copy: the Windows disk is several gigabytes and the
            // phone needs the free space for QEMU. Copy only when a move fails.
            do {
                try FileManager.default.moveItem(at: payload, to: osDisk)
            } catch {
                try FileManager.default.copyItem(at: payload, to: osDisk)
                try? FileManager.default.removeItem(at: payload)
            }
        }
        // QEMU must open the Windows disk read-write. A file imported from
        // Files can keep a read-only mode, so make the copied disk writable.
        try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: osDisk.path)
        log("Attached the Windows Phone disk as \(osDiskName).")

        // x86 Windows 10 Mobile. The x86 core supplies SeaBIOS, std VGA and
        // the e1000 option ROM from its bundled pcbios folder. No UEFI image
        // is needed, and the VHD is the only boot file.
        if catalogItem?.guestArchitecture == .x86 {
            let notes = [
                "Windows 10 Mobile build 14393 (x86) from a community Internet Archive ZIP of Microsoft's emulator disk. ePhone does not host the file. Microsoft's licence applies.",
                "The x86 core boots it with q35, Core 2 Duo, 2 cores, 1536 MB RAM by default (1 to 2 GB in the slider), an IDE disk, std VGA, USB tablet and an e1000 network card.",
                "A PC QEMU test reached the Windows 10 Mobile Start screen (1024 × 768). An iPhone boot has not been seen yet. The iPhone core is an interpreter, so expect a much longer first boot.",
                "The VHD is dynamic: it starts at 2.9 GB with a 10 GB virtual size. Windows writes grow it, so keep free space for it. The storage slider does not resize it."
            ]
            log("Windows x86: \(osDiskName) is ready for the x86 core (q35).")
            return DeviceManifest(primaryDisk: osDiskName,
                                  userDataDisk: nil,
                                  snapshotDisk: nil,
                                  kernel: nil,
                                  ramdisk: nil,
                                  bios: nil,
                                  guestProfile: "windows-x86",
                                  bootArguments: nil,
                                  machine: "q35",
                                  cpu: "core2duo",
                                  extraQEMUArgs: catalogItem?.qemuArgs ?? [],
                                  displayWidth: 1024,
                                  displayHeight: 768,
                                  notes: notes,
                                  installedAt: Date())
        }

        // Windows 10 ARM32 build 15035 needs a 32-bit ARM UEFI firmware. A
        // prepared VHD archive may include the Linaro 15.10/15.12 firmware that
        // this build was tested with. Prefer that file when it has a known
        // name; otherwise fall back to the AAVMF32 firmware in the app bundle.
        let firmwareDestination = directory.appendingPathComponent("uefi-arm32.fd")
        let firmwareNames = ["QEMU_EFI.fd", "QEMU_EFI_1512.fd", "QEMU_EFI_1510.fd", "QEMU_EFI-arm32.fd"]
        let suppliedFirmware = firmwareNames.lazy.compactMap { name in
            files.first { $0.lastPathComponent.caseInsensitiveCompare(name) == .orderedSame }
        }.first

        var biosName: String?
        if let suppliedFirmware = suppliedFirmware {
            let values = try? suppliedFirmware.resourceValues(forKeys: [.fileSizeKey])
            let size = values?.fileSize ?? 0
            if size >= 64 * 1024 {
                try? FileManager.default.removeItem(at: firmwareDestination)
                try FileManager.default.copyItem(at: suppliedFirmware, to: firmwareDestination)
                biosName = firmwareDestination.lastPathComponent
                log("Attached the 32-bit ARM firmware from the imported archive.")
            } else {
                log("Ignored a small or unreadable QEMU_EFI.fd in the archive.")
            }
        }

        if biosName == nil,
           let firmware = Bundle.main.url(forResource: "edk2-arm-code", withExtension: "fd") {
            try? FileManager.default.removeItem(at: firmwareDestination)
            try? FileManager.default.copyItem(at: firmware, to: firmwareDestination)
            if FileManager.default.fileExists(atPath: firmwareDestination.path) {
                biosName = firmwareDestination.lastPathComponent
                log("Attached the bundled 32-bit ARM UEFI firmware.")
            }
        }

        guard let biosName = biosName else {
            throw InstallerError.noPayloadFound("No 32-bit ARM UEFI firmware was found. Reinstall the full IPA, or include QEMU_EFI.fd from the VHD recipe in the ZIP.")
        }

        var notes: [String] = []
        notes.append("Windows Phone needs a bootable 32-bit Windows VHD. ePhone ships the firmware, not the Windows image.")
        if suppliedFirmware == nil {
            notes.append("The bundled AAVMF32 firmware is a fallback. If Windows stops with 0xC0000017, rebuild the ZIP with the Linaro 15.10/15.12 QEMU_EFI.fd from the BetaArchive recipe.")
        }
        notes.append("Microsoft's x86 Windows Phone emulator images use the separate x86 preset. This ARM32 path stays bring-your-own, and no Lumia image has been verified with it.")

        return DeviceManifest(primaryDisk: osDiskName,
                              userDataDisk: nil,
                              snapshotDisk: nil,
                              kernel: nil,
                              ramdisk: nil,
                              bios: biosName,
                              bootArguments: nil,
                              machine: "virt,highmem=false",
                              cpu: "cortex-a15",
                              extraQEMUArgs: catalogItem?.qemuArgs ?? [],
                              displayWidth: 720,
                              displayHeight: 1280,
                              notes: notes,
                              installedAt: Date())
    }

    // MARK: - Helpers

    private static func largest(_ files: [URL],
                                extensions: [String],
                                excludingNames: [String]) -> URL? {
        files
            .filter { extensions.contains($0.pathExtension.lowercased()) }
            .filter { !excludingNames.contains($0.lastPathComponent.lowercased()) }
            .filter { !$0.hasDirectoryPath }
            .sorted { ArchiveExtractor.fileSize($0) > ArchiveExtractor.fileSize($1) }
            .first
    }

    private static func relativePath(of url: URL, in directory: URL) -> String {
        let base = directory.standardizedFileURL.path
        let path = url.standardizedFileURL.path
        guard path.hasPrefix(base) else { return url.lastPathComponent }
        var relative = String(path.dropFirst(base.count))
        while relative.hasPrefix("/") {
            relative.removeFirst()
        }
        return relative
    }
}
