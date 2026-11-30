const path = require('node:path');

const VARIABLE = 'NWN_STOCK_ENGINE_LOG_DIRECTORY';

function configureStockEngineLogDirectory(environment, { runtimeKind, isolatedDirectory, settingsDirectory, portableData }) {
 for (const key of Object.keys(environment)) {
  if (key.toUpperCase() === VARIABLE) delete environment[key];
 }
 if (runtimeKind !== 'client') return;

 const root = isolatedDirectory ?? (portableData ? path.join(portableData, 'logs') : settingsDirectory);
 if (typeof root === 'string' && path.isAbsolute(root)) {
  environment[VARIABLE] = path.join(root, 'stock-engine-logs');
 }
}

module.exports = { configureStockEngineLogDirectory };
