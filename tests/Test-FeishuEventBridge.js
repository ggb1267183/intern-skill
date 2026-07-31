'use strict';

const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { performance } = require('node:perf_hooks');
const { PassThrough } = require('node:stream');

const {
  CLI_FAILURE_STAGE,
  EVENT_KEYS,
  createFeishuEventBridge,
  createNamedPipeSink,
  formatCliFailure,
  parseStartupLine,
  runCli,
} = require('../scripts/FeishuEventBridge.cjs');

const SECRET = 'never-print-this-secret-value';
const MESSAGE_ID = 'om_never_print_this_identifier';
const TOKEN = 'A'.repeat(43);

function makeSink() {
  const records = [];
  return {
    records,
    async write(record) {
      records.push(record);
    },
    async close() {},
  };
}

function makeFakeSdk(options = {}) {
  const state = { handlers: null, wsOptions: null, dispatcherOptions: null, closed: null };
  class EventDispatcher {
    constructor(dispatcherOptions) {
      state.dispatcherOptions = dispatcherOptions;
      dispatcherOptions.logger.error(SECRET, MESSAGE_ID);
    }

    register(handlers) {
      state.handlers = handlers;
      return this;
    }
  }

  class WSClient {
    constructor(wsOptions) {
      state.wsOptions = wsOptions;
      wsOptions.logger.warn(SECRET, MESSAGE_ID);
    }

    async start({ eventDispatcher }) {
      state.eventDispatcher = eventDispatcher;
      if (options.readyOnStart) {
        state.wsOptions.onReady();
      }
    }

    close(closeOptions) {
      state.closed = closeOptions;
    }
  }

  return {
    sdk: { EventDispatcher, WSClient, LoggerLevel: { fatal: 0 } },
    state,
  };
}

function bridgeOptions(sdk, sink, overrides = {}) {
  return {
    sdk,
    sink,
    appId: 'cli_0123456789abcdef',
    appSecret: SECRET,
    handshakeToken: TOKEN,
    queueCapacity: 16,
    now: () => new Date('2026-07-14T12:00:00.000Z'),
    ...overrides,
  };
}

async function testStrictStartupParsing() {
  const valid = {
    appId: 'cli_0123456789abcdef',
    appSecret: SECRET,
    handshakeToken: TOKEN,
    pipeName: 'intern-skill-event-bridge.test',
    queueCapacity: 256,
  };
  assert.deepEqual(parseStartupLine(`${JSON.stringify(valid)}\r\n`), valid);
  assert.deepEqual(parseStartupLine(`\ufeff${JSON.stringify(valid)}`), valid);
  assert.throws(() => parseStartupLine(`\ufeff\ufeff${JSON.stringify(valid)}`));
  assert.throws(() => parseStartupLine(` ${JSON.stringify(valid)}`));
  assert.throws(() => parseStartupLine(`\t${JSON.stringify(valid)}`));
  assert.throws(() => parseStartupLine(`\ufeff ${JSON.stringify(valid)}`));
  assert.throws(() => parseStartupLine(`\u200b${JSON.stringify(valid)}`));
  assert.throws(
    () => parseStartupLine('{"appId":"cli_0123456789abcdef","appId":"cli_0123456789abcdef","appSecret":"never-print-this-secret-value","handshakeToken":"AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA","pipeName":"safe","queueCapacity":256}'),
    /duplicate_startup_key/,
  );
  assert.throws(() => parseStartupLine(`${JSON.stringify(valid)}\n\n`));
  assert.throws(() => parseStartupLine(JSON.stringify({ ...valid, extra: true })));
  assert.throws(() => parseStartupLine(JSON.stringify({ ...valid, pipeName: '..\\unsafe' })));
  assert.throws(() => parseStartupLine(JSON.stringify({ ...valid, handshakeToken: 'short' })));
}

async function testNamedPipeUsesValidatedBasename() {
  const { EventEmitter } = require('node:events');
  let connectedPath;
  let written = '';
  class FakeSocket extends EventEmitter {
    constructor() {
      super();
      this.destroyed = false;
    }

    write(value, encoding, callback) {
      assert.equal(encoding, 'utf8');
      written += value;
      queueMicrotask(() => callback());
    }

    end(callback) {
      this.destroyed = true;
      queueMicrotask(() => {
        this.emit('close');
        callback();
      });
    }

    destroy() {
      this.destroyed = true;
      this.emit('close');
    }
  }
  const fakeNet = {
    createConnection(pipePath) {
      connectedPath = pipePath;
      const socket = new FakeSocket();
      queueMicrotask(() => socket.emit('connect'));
      return socket;
    },
  };
  const sink = createNamedPipeSink('intern-skill.safe', fakeNet);
  await sink.connect();
  await sink.write({ handshakeToken: TOKEN });
  await sink.close();
  assert.equal(connectedPath, '\\\\.\\pipe\\intern-skill.safe');
  assert.equal(written, `${JSON.stringify({ handshakeToken: TOKEN })}\n`);
}

async function testFastCallbackAndIdentifierPreservation() {
  const sink = makeSink();
  const fake = makeFakeSdk();
  const bridge = createFeishuEventBridge(bridgeOptions(fake.sdk, sink));
  await bridge.start();
  assert.deepEqual(sink.records[0], { handshakeToken: TOKEN });
  assert.equal(Object.keys(sink.records[0]).length, 1);

  const payload = {
    message: {
      message_id: MESSAGE_ID,
      content: '{"text":"engineering discussion"}',
    },
  };
  const begin = performance.now();
  const result = await fake.state.handlers[EVENT_KEYS.receive](payload);
  const elapsed = performance.now() - begin;
  assert.ok(elapsed < 3000, `callback took ${elapsed}ms`);
  assert.deepEqual(result, {});
  await bridge.whenIdle();

  assert.equal(sink.records[1].kind, 'receive');
  assert.strictEqual(sink.records[1].payload, payload);
  assert.equal(sink.records[1].payload.message.message_id, MESSAGE_ID);
  assert.deepEqual(Object.keys(sink.records[1]), ['sequence', 'receivedAt', 'kind', 'payload']);
  assert.equal(sink.records[1].sequence, 1);
  assert.equal(sink.records[1].receivedAt, '2026-07-14T12:00:00.000Z');
  await bridge.stop();
}

async function testQueueOverflowLatchesGap() {
  const sink = makeSink();
  const fake = makeFakeSdk();
  const bridge = createFeishuEventBridge(bridgeOptions(fake.sdk, sink, { queueCapacity: 4 }));
  await bridge.start();

  const callbacks = [];
  for (let index = 0; index < 12; index += 1) {
    callbacks.push(fake.state.handlers[EVENT_KEYS.receive]({
      message: { message_id: `om_${index}`, content: '{}' },
    }));
  }
  await Promise.all(callbacks);
  await bridge.whenIdle();

  const events = sink.records.slice(1);
  assert.deepEqual(events.map((event) => event.sequence), [1, 2, 3, 4, 5]);
  assert.deepEqual(events.map((event) => event.kind), [
    'receive', 'receive', 'receive', 'receive', 'gap',
  ]);
  assert.deepEqual(events[4].payload, { reason: 'queue_overflow' });
  assert.equal(events.filter((event) => event.kind === 'gap').length, 1);
  await bridge.stop();
}

async function testLifecycleRecallAndFatalControls() {
  const sink = makeSink();
  const fake = makeFakeSdk({ readyOnStart: true });
  const bridge = createFeishuEventBridge(bridgeOptions(fake.sdk, sink));
  await bridge.start();
  fake.state.wsOptions.onReconnecting();
  fake.state.wsOptions.onReconnected();
  await fake.state.handlers[EVENT_KEYS.recalled]({
    message_id: MESSAGE_ID,
    recall_time: '1784030400000',
  });
  fake.state.wsOptions.onError(new Error(`${SECRET}:${MESSAGE_ID}`));
  await bridge.whenIdle();

  const events = sink.records.slice(1);
  assert.deepEqual(events.map((event) => event.kind), [
    'ready', 'reconnecting', 'reconnected', 'recalled', 'fatal',
  ]);
  assert.deepEqual(events[0].payload, null);
  assert.deepEqual(events[1].payload, null);
  assert.deepEqual(events[2].payload, null);
  assert.equal(events[3].payload.message_id, MESSAGE_ID);
  assert.deepEqual(events[4].payload, { reason: 'sdk_error' });
  assert.equal(JSON.stringify(events[4]).includes(SECRET), false);
  await bridge.stop();
  assert.deepEqual(fake.state.closed, { force: false });
}

async function testNoConsoleLeakageAndNoOutboundSurface() {
  const captured = [];
  const originals = {};
  for (const method of ['log', 'error', 'warn', 'info', 'debug']) {
    originals[method] = console[method];
    console[method] = (...args) => captured.push(args.join(' '));
  }
  try {
    const sink = makeSink();
    const fake = makeFakeSdk({ readyOnStart: true });
    const bridge = createFeishuEventBridge(bridgeOptions(fake.sdk, sink));
    await bridge.start();
    await fake.state.handlers[EVENT_KEYS.receive]({
      message: { message_id: MESSAGE_ID, content: SECRET },
    });
    fake.state.wsOptions.onError(new Error(`${SECRET}:${MESSAGE_ID}`));
    await bridge.whenIdle();
    await bridge.stop();
  } finally {
    for (const method of Object.keys(originals)) {
      console[method] = originals[method];
    }
  }
  assert.deepEqual(captured, []);

  const source = fs.readFileSync(
    path.join(__dirname, '..', 'scripts', 'FeishuEventBridge.cjs'),
    'utf8',
  );
  assert.equal(/new\s+sdk\.Client\b/.test(source), false);
  assert.equal(/createLarkChannel|\.send\s*\(|message\.create|message\.reply/.test(source), false);
  const packageJson = JSON.parse(fs.readFileSync(path.join(__dirname, '..', 'package.json'), 'utf8'));
  assert.deepEqual(packageJson.dependencies, { '@larksuiteoapi/node-sdk': '1.70.0' });
  assert.equal(packageJson.type, 'commonjs');
}

async function testCliFailureStageIsFixedAndSanitized() {
  const stdin = new PassThrough();
  let stdoutText = '';
  let stderrText = '';
  const startup = {
    appId: 'cli_0123456789abcdef',
    appSecret: SECRET,
    handshakeToken: TOKEN,
    pipeName: 'intern-skill-event-bridge.test',
    queueCapacity: 256,
  };
  stdin.end(JSON.stringify(startup));
  const maliciousError = new Error(`${SECRET}:${MESSAGE_ID}:C:\\private\\credential.txt`);
  await runCli({
    stdin,
    stdout: { write(value) { stdoutText += value; } },
    stderr: { write(value) { stderrText += value; } },
    argv: ['node', 'bridge'],
    sdk: {},
    netModule: { createConnection() { throw maliciousError; } },
  });
  assert.equal(stdoutText, '');
  assert.equal(stderrText, formatCliFailure(CLI_FAILURE_STAGE.pipeConnect));
  assert.equal(stderrText.includes(SECRET), false);
  assert.equal(stderrText.includes(MESSAGE_ID), false);
  assert.equal(stderrText.includes('private'), false);
  assert.equal(stderrText.includes('Error'), false);
  assert.equal(formatCliFailure('untrusted'), formatCliFailure(CLI_FAILURE_STAGE.internal));
  process.exitCode = 0;
}

async function run() {
  const tests = [
    testStrictStartupParsing,
    testNamedPipeUsesValidatedBasename,
    testFastCallbackAndIdentifierPreservation,
    testQueueOverflowLatchesGap,
    testLifecycleRecallAndFatalControls,
    testNoConsoleLeakageAndNoOutboundSurface,
    testCliFailureStageIsFixedAndSanitized,
  ];
  for (const test of tests) {
    await test();
  }
  process.stdout.write(`Feishu event bridge tests passed: ${tests.length}/${tests.length}.\n`);
}

run().catch(() => {
  process.stderr.write('Feishu event bridge tests failed.\n');
  process.exitCode = 1;
});
