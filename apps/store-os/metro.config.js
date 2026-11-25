// Expo's default Metro set-up understands pnpm workspaces (shared core/* modules are TypeScript source).
const { getDefaultConfig } = require('expo/metro-config');
module.exports = getDefaultConfig(__dirname);
