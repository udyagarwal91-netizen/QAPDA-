/** Feature switches for the admin screens of this slice (CLAUDE.md rule 7; migration 0011). */
export const ADMIN_SWITCHES = {
  approvals: 'admin.approvals',
  mrpApprovals: 'admin.mrp_approvals',
  rateSettings: 'admin.rate_settings',
  tiers: 'admin.tiers',
} as const;

/** Brand Panel listing switches (migration 0012). */
export const CATALOG_SWITCHES = {
  listing: 'catalog.listing',
  bulkUpload: 'catalog.bulk_upload',
} as const;
