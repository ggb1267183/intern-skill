'use strict';

const { parseStartupLine } = require('../../scripts/FeishuEventBridge.cjs');

let input = '';
process.stdin.setEncoding('utf8');
process.stdin.on('data', (chunk) => {
  input += chunk;
});
process.stdin.once('end', () => {
  try {
    if (input.length === 0 || input.charCodeAt(0) !== 0xfeff || input.charCodeAt(1) === 0xfeff) {
      throw new Error('invalid_fixture_input');
    }
    parseStartupLine(input);
    process.stdout.write('FEISHU_EVENT_STARTUP_FIXTURE_OK\n');
  } catch {
    process.stderr.write('FEISHU_EVENT_STARTUP_FIXTURE_FAILED\n');
    process.exitCode = 1;
  }
});
