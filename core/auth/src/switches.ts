/** Feature switches for login and KYC (CLAUDE.md rule 7; rows in config.feature_switches, migration 0008). */
export const AUTH_SWITCHES = {
  selfRegistration: 'auth.self_registration',
  teamInvites: 'auth.team_invites',
  bankChange: 'auth.bank_change',
} as const;
