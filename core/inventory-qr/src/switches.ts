/**
 * Feature switches for this module (CLAUDE.md rule 7). Each is off until QAPDA turns it on in
 * `config.feature_switches` (migration 0007), for everyone or for one organisation at a time.
 * Apps check the switch before showing the screen that uses the feature.
 */
export const INVENTORY_SWITCHES = {
  qrStickers: 'inventory.qr_stickers',
  boxLabels: 'inventory.box_labels',
  offlineScanQueue: 'inventory.offline_scan_queue',
  receiveByBox: 'inventory.receive_by_box',
  returnBoxing: 'inventory.return_boxing',
} as const;
