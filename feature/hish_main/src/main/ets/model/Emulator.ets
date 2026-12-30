interface PortMapping {
  guest?: number
  host?: number
  hostAddress?: string
}

interface RootFilesystem {
  id: string
  name: string
  path: string
}

interface Emulator {
  id: string
  name: string,
  cpu: number,
  memory: number,
  init: string
  portMapping: PortMapping[]
  rootVda: string,
  rootFilesystem: string
  sharedFolderReadonly: boolean
}

const defaultRootfs: RootFilesystem = {
  id: 'rootfs_aarch64',
  name: 'Ubuntu 24.04',
  path: 'roots/rootfs_aarch64.qcow2'
}

const defaultEmulator: Emulator = {
  id: 'rootfs_aarch64',
  name: 'Ubuntu 24.04 · Antigravity',
  cpu: 2,
  memory: 2048,
  init: '/sbin/init',
  portMapping: [],
  rootVda: '/dev/sda',
  rootFilesystem: 'vm/rootfs_aarch64.qcow2',
  sharedFolderReadonly: false
}

export { Emulator, PortMapping, RootFilesystem, defaultEmulator, defaultRootfs }
