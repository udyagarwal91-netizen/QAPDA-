// Expo's default Metro set-up understands pnpm workspaces (shared core/* modules are TypeScript source).
const { getDefaultConfig } = require('expo/metro-config');
const config = getDefaultConfig(__dirname);

// pdf-lib (sticker and label PDFs) uses tslib 1.x, whose "import" entry reads the helpers from a default export that
// Metro's web build leaves undefined ("Cannot destructure property '__extends'"). Use tslib's plain ES module instead.
const resolve = config.resolver.resolveRequest;
config.resolver.resolveRequest = (context, moduleName, platform) => {
  const next = resolve ?? context.resolveRequest;
  if (moduleName === 'tslib') return next(context, 'tslib/tslib.es6.js', platform);
  return next(context, moduleName, platform);
};
module.exports = config;
