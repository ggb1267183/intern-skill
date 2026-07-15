'use strict';

const net = require('node:net');

const EVENT_KEYS = Object.freeze({
  receive: 'im.message.receive_v1',
  recalled: 'im.message.recalled_v1',
});

const EVENT_KINDS = new Set([
  'receive',
  'recalled',
  'ready',
  'reconnecting',
  'reconnected',
  'gap',
  'fatal',
]);

const STARTUP_KEYS = Object.freeze([
  'appId',
  'appSecret',
  'handshakeToken',
  'pipeName',
  'queueCapacity',
]);

const FIXED_STATUS = Object.freeze({
  started: 'FEISHU_EVENT_BRIDGE_STARTED',
  stopped: 'FEISHU_EVENT_BRIDGE_STOPPED',
  failed: 'FEISHU_EVENT_BRIDGE_FAILED',
});

const CLI_FAILURE_STAGE = Object.freeze({
  args: 'ARGS',
  sdkLoad: 'SDK_LOAD',
  stdinRead: 'STDIN_READ',
  startupParse: 'STARTUP_PARSE',
  startupInput: 'STARTUP_INPUT',
  startupLines: 'STARTUP_LINES',
  startupJson: 'STARTUP_JSON',
  startupDuplicateKey: 'STARTUP_DUPLICATE_KEY',
  startupShape: 'STARTUP_SHAPE',
  startupAppId: 'STARTUP_APP_ID',
  startupAppSecret: 'STARTUP_APP_SECRET',
  startupPipeName: 'STARTUP_PIPE_NAME',
  startupHandshakeToken: 'STARTUP_HANDSHAKE_TOKEN',
  startupQueueCapacity: 'STARTUP_QUEUE_CAPACITY',
  pipeCreate: 'PIPE_CREATE',
  pipeConnect: 'PIPE_CONNECT',
  bridgeCreate: 'BRIDGE_CREATE',
  bridgeStart: 'BRIDGE_START',
  pipeRuntime: 'PIPE_RUNTIME',
  shutdown: 'SHUTDOWN',
  internal: 'INTERNAL',
});

const CLI_FAILURE_STAGE_VALUES = new Set(Object.values(CLI_FAILURE_STAGE));

function formatCliFailure(stage) {
  const safeStage = CLI_FAILURE_STAGE_VALUES.has(stage) ? stage : CLI_FAILURE_STAGE.internal;
  return `${FIXED_STATUS.failed};STAGE=${safeStage}\n`;
}

function getStartupFailureStage(error) {
  const byCode = Object.freeze({
    invalid_startup_input: CLI_FAILURE_STAGE.startupInput,
    startup_must_be_one_line: CLI_FAILURE_STAGE.startupLines,
    invalid_startup_json: CLI_FAILURE_STAGE.startupJson,
    duplicate_startup_key: CLI_FAILURE_STAGE.startupDuplicateKey,
    invalid_startup_shape: CLI_FAILURE_STAGE.startupShape,
    invalid_app_id: CLI_FAILURE_STAGE.startupAppId,
    invalid_app_secret: CLI_FAILURE_STAGE.startupAppSecret,
    invalid_pipe_name: CLI_FAILURE_STAGE.startupPipeName,
    invalid_handshake_token: CLI_FAILURE_STAGE.startupHandshakeToken,
    invalid_queue_capacity: CLI_FAILURE_STAGE.startupQueueCapacity,
  });
  if (!error || typeof error !== 'object' || typeof error.code !== 'string') {
    return CLI_FAILURE_STAGE.startupParse;
  }
  return byCode[error.code] || CLI_FAILURE_STAGE.startupParse;
}

const GAP_REASON = Object.freeze({ reason: 'queue_overflow' });
const FATAL_REASON = Object.freeze({ reason: 'sdk_error' });
const SILENT_LOGGER = Object.freeze({
  error() {},
  warn() {},
  info() {},
  debug() {},
  trace() {},
});

function fixedError(code) {
  const error = new Error(code);
  error.code = code;
  return error;
}

function skipWhitespace(text, index) {
  let cursor = index;
  while (cursor < text.length && /[ \t]/.test(text[cursor])) {
    cursor += 1;
  }
  return cursor;
}

function scanJsonString(text, index) {
  if (text[index] !== '"') {
    throw fixedError('invalid_startup_json');
  }
  let cursor = index + 1;
  while (cursor < text.length) {
    const char = text[cursor];
    if (char === '"') {
      return cursor + 1;
    }
    if (char === '\\') {
      cursor += 1;
      if (cursor >= text.length) {
        throw fixedError('invalid_startup_json');
      }
      if (text[cursor] === 'u') {
        const unicode = text.slice(cursor + 1, cursor + 5);
        if (!/^[0-9a-fA-F]{4}$/.test(unicode)) {
          throw fixedError('invalid_startup_json');
        }
        cursor += 4;
      }
    } else if (char.charCodeAt(0) < 0x20) {
      throw fixedError('invalid_startup_json');
    }
    cursor += 1;
  }
  throw fixedError('invalid_startup_json');
}

function scanJsonValue(text, index) {
  let cursor = index;
  let objectDepth = 0;
  let arrayDepth = 0;
  while (cursor < text.length) {
    const char = text[cursor];
    if (char === '"') {
      cursor = scanJsonString(text, cursor);
      continue;
    }
    if (char === '{') {
      objectDepth += 1;
    } else if (char === '}') {
      if (objectDepth === 0 && arrayDepth === 0) {
        return cursor;
      }
      objectDepth -= 1;
      if (objectDepth < 0) {
        throw fixedError('invalid_startup_json');
      }
    } else if (char === '[') {
      arrayDepth += 1;
    } else if (char === ']') {
      arrayDepth -= 1;
      if (arrayDepth < 0) {
        throw fixedError('invalid_startup_json');
      }
    } else if (char === ',' && objectDepth === 0 && arrayDepth === 0) {
      return cursor;
    }
    cursor += 1;
  }
  return cursor;
}

function assertUniqueTopLevelKeys(text) {
  let cursor = skipWhitespace(text, 0);
  if (text[cursor] !== '{') {
    throw fixedError('invalid_startup_json');
  }
  cursor = skipWhitespace(text, cursor + 1);
  const keys = new Set();
  if (text[cursor] === '}') {
    return;
  }
  while (cursor < text.length) {
    const keyStart = cursor;
    const keyEnd = scanJsonString(text, keyStart);
    let key;
    try {
      key = JSON.parse(text.slice(keyStart, keyEnd));
    } catch {
      throw fixedError('invalid_startup_json');
    }
    if (keys.has(key)) {
      throw fixedError('duplicate_startup_key');
    }
    keys.add(key);
    cursor = skipWhitespace(text, keyEnd);
    if (text[cursor] !== ':') {
      throw fixedError('invalid_startup_json');
    }
    cursor = skipWhitespace(text, cursor + 1);
    const valueEnd = scanJsonValue(text, cursor);
    if (valueEnd === cursor) {
      throw fixedError('invalid_startup_json');
    }
    cursor = skipWhitespace(text, valueEnd);
    if (text[cursor] === ',') {
      cursor = skipWhitespace(text, cursor + 1);
      continue;
    }
    if (text[cursor] === '}') {
      cursor = skipWhitespace(text, cursor + 1);
      if (cursor !== text.length) {
        throw fixedError('invalid_startup_json');
      }
      return;
    }
    throw fixedError('invalid_startup_json');
  }
  throw fixedError('invalid_startup_json');
}

function parseStartupLine(rawInput) {
  if (typeof rawInput !== 'string' || rawInput.length === 0 || rawInput.length > 65536) {
    throw fixedError('invalid_startup_input');
  }
  let line = rawInput;
  if (line.charCodeAt(0) === 0xfeff) {
    line = line.slice(1);
    if (line.length === 0 || line.charCodeAt(0) === 0xfeff) {
      throw fixedError('invalid_startup_input');
    }
  }
  if (line[0] !== '{') {
    throw fixedError('invalid_startup_input');
  }
  if (line.endsWith('\r\n')) {
    line = line.slice(0, -2);
  } else if (line.endsWith('\n')) {
    line = line.slice(0, -1);
  }
  if (line.includes('\r') || line.includes('\n')) {
    throw fixedError('startup_must_be_one_line');
  }

  assertUniqueTopLevelKeys(line);
  let parsed;
  try {
    parsed = JSON.parse(line);
  } catch {
    throw fixedError('invalid_startup_json');
  }
  if (parsed === null || typeof parsed !== 'object' || Array.isArray(parsed)) {
    throw fixedError('invalid_startup_shape');
  }
  const actualKeys = Object.keys(parsed).sort();
  if (actualKeys.length !== STARTUP_KEYS.length ||
      actualKeys.some((key, index) => key !== STARTUP_KEYS[index])) {
    throw fixedError('invalid_startup_shape');
  }
  if (typeof parsed.appId !== 'string' || !/^cli_[0-9a-fA-F]{16}$/.test(parsed.appId)) {
    throw fixedError('invalid_app_id');
  }
  if (typeof parsed.appSecret !== 'string' ||
      !/^[\x21-\x7e]{16,512}$/.test(parsed.appSecret)) {
    throw fixedError('invalid_app_secret');
  }
  if (typeof parsed.pipeName !== 'string' ||
      !/^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$/.test(parsed.pipeName)) {
    throw fixedError('invalid_pipe_name');
  }
  if (typeof parsed.handshakeToken !== 'string' ||
      !/^[A-Za-z0-9_-]{32,256}$/.test(parsed.handshakeToken)) {
    throw fixedError('invalid_handshake_token');
  }
  if (!Number.isSafeInteger(parsed.queueCapacity) ||
      parsed.queueCapacity < 4 || parsed.queueCapacity > 65536) {
    throw fixedError('invalid_queue_capacity');
  }
  return parsed;
}

function createProtocolRecord(sequence, receivedAt, kind, payload) {
  if (!EVENT_KINDS.has(kind)) {
    throw fixedError('invalid_protocol_kind');
  }
  return Object.freeze({ sequence, receivedAt, kind, payload });
}

function createFeishuEventBridge(options) {
  if (!options || typeof options !== 'object') {
    throw fixedError('invalid_bridge_options');
  }
  const {
    sdk,
    sink,
    appId,
    appSecret,
    handshakeToken,
    queueCapacity,
    now = () => new Date(),
    schedule = queueMicrotask,
    onTerminal = () => {},
  } = options;
  if (!sdk || typeof sdk.WSClient !== 'function' || typeof sdk.EventDispatcher !== 'function') {
    throw fixedError('invalid_sdk');
  }
  if (!sink || typeof sink.write !== 'function') {
    throw fixedError('invalid_sink');
  }
  if (!Number.isSafeInteger(queueCapacity) || queueCapacity < 1) {
    throw fixedError('invalid_queue_capacity');
  }
  if (typeof handshakeToken !== 'string' || handshakeToken.length === 0) {
    throw fixedError('invalid_handshake_token');
  }

  const queue = [];
  const idleWaiters = [];
  let nextSequence = 1;
  let writerScheduled = false;
  let writerRunning = false;
  let writerFailed = false;
  let accepting = false;
  let started = false;
  let stopped = false;
  let gapLatched = false;
  let gapQueued = false;
  let wsClient;
  let stopPromise;

  function timestamp() {
    const value = now();
    const date = value instanceof Date ? value : new Date(value);
    if (Number.isNaN(date.getTime())) {
      throw fixedError('invalid_clock');
    }
    return date.toISOString();
  }

  function newRecord(kind, payload) {
    const record = createProtocolRecord(nextSequence, timestamp(), kind, payload);
    nextSequence += 1;
    return record;
  }

  function resolveIdle() {
    if (writerRunning || writerScheduled || queue.length !== 0) {
      return;
    }
    while (idleWaiters.length > 0) {
      idleWaiters.shift()();
    }
  }

  function addGapIfPossible() {
    if (gapLatched && !gapQueued && queue.length < queueCapacity) {
      queue.push(newRecord('gap', GAP_REASON));
      gapQueued = true;
    }
  }

  function failWriter() {
    writerFailed = true;
    accepting = false;
    queue.length = 0;
    try {
      if (wsClient && typeof wsClient.close === 'function') {
        wsClient.close({ force: true });
      }
    } catch {
      // The SDK logger is silent and shutdown is best-effort.
    }
    try {
      onTerminal('pipe_error');
    } catch {
      // A caller-provided terminal hook cannot affect bridge safety.
    }
  }

  async function pump() {
    if (writerRunning || writerFailed) {
      return;
    }
    writerRunning = true;
    writerScheduled = false;
    try {
      while (queue.length > 0 && !writerFailed) {
        const record = queue[0];
        try {
          await sink.write(record);
        } catch {
          failWriter();
          break;
        }
        if (queue[0] === record) {
          queue.shift();
        }
        addGapIfPossible();
      }
    } finally {
      writerRunning = false;
      if (queue.length > 0 && !writerFailed) {
        kickWriter();
      } else {
        resolveIdle();
      }
    }
  }

  function kickWriter() {
    if (writerScheduled || writerRunning || writerFailed || queue.length === 0) {
      return;
    }
    writerScheduled = true;
    schedule(() => {
      writerScheduled = false;
      void pump();
    });
  }

  function enqueue(kind, payload) {
    if (!accepting || writerFailed || stopped) {
      return false;
    }
    if (queue.length >= queueCapacity) {
      gapLatched = true;
      return false;
    }
    queue.push(newRecord(kind, payload));
    kickWriter();
    return true;
  }

  function whenIdle() {
    if (!writerRunning && !writerScheduled && queue.length === 0) {
      return Promise.resolve();
    }
    return new Promise((resolve) => idleWaiters.push(resolve));
  }

  async function start() {
    if (started || stopped) {
      throw fixedError('bridge_already_started');
    }
    started = true;
    await sink.write(Object.freeze({ handshakeToken }));
    accepting = true;

    const dispatcher = new sdk.EventDispatcher({
      logger: SILENT_LOGGER,
      loggerLevel: sdk.LoggerLevel ? sdk.LoggerLevel.fatal : 0,
    }).register({
      [EVENT_KEYS.receive]: async (data) => {
        enqueue('receive', data);
        return {};
      },
      [EVENT_KEYS.recalled]: async (data) => {
        enqueue('recalled', data);
        return {};
      },
    });

    wsClient = new sdk.WSClient({
      appId,
      appSecret,
      logger: SILENT_LOGGER,
      loggerLevel: sdk.LoggerLevel ? sdk.LoggerLevel.fatal : 0,
      onReady: () => enqueue('ready', null),
      onError: () => enqueue('fatal', FATAL_REASON),
      onReconnecting: () => enqueue('reconnecting', null),
      onReconnected: () => enqueue('reconnected', null),
    });
    await Promise.resolve(wsClient.start({ eventDispatcher: dispatcher }));
  }

  function stop() {
    if (stopPromise) {
      return stopPromise;
    }
    stopPromise = (async () => {
      accepting = false;
      stopped = true;
      try {
        if (wsClient && typeof wsClient.close === 'function') {
          wsClient.close({ force: false });
        }
      } catch {
        // Shutdown remains best-effort and never logs SDK details.
      }
      await whenIdle();
      if (typeof sink.close === 'function') {
        try {
          await sink.close();
        } catch {
          // Pipe shutdown errors contain no actionable public information.
        }
      }
    })();
    return stopPromise;
  }

  function getState() {
    return Object.freeze({
      started,
      stopped,
      accepting,
      writerFailed,
      buffered: queue.length,
      gapLatched,
      gapQueued,
      nextSequence,
    });
  }

  return Object.freeze({ start, stop, whenIdle, getState });
}

function createNamedPipeSink(pipeName, netModule = net) {
  if (typeof pipeName !== 'string' ||
      !/^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$/.test(pipeName)) {
    throw fixedError('invalid_pipe_name');
  }
  const pipePath = `\\\\.\\pipe\\${pipeName}`;
  let socket;
  let failed = false;

  async function connect() {
    if (socket) {
      throw fixedError('pipe_already_connected');
    }
    await new Promise((resolve, reject) => {
      let settled = false;
      socket = netModule.createConnection(pipePath);
      const finish = (error) => {
        if (settled) {
          return;
        }
        settled = true;
        socket.removeListener('connect', onConnect);
        socket.removeListener('error', onError);
        if (error) {
          failed = true;
          reject(fixedError('pipe_connect_failed'));
        } else {
          resolve();
        }
      };
      const onConnect = () => finish();
      const onError = () => finish(fixedError('pipe_connect_failed'));
      socket.once('connect', onConnect);
      socket.once('error', onError);
    });
    socket.on('error', () => {
      failed = true;
    });
  }

  function write(record) {
    if (!socket || failed || socket.destroyed) {
      return Promise.reject(fixedError('pipe_write_failed'));
    }
    let line;
    try {
      line = `${JSON.stringify(record)}\n`;
    } catch {
      return Promise.reject(fixedError('pipe_write_failed'));
    }
    return new Promise((resolve, reject) => {
      socket.write(line, 'utf8', (error) => {
        if (error || failed) {
          reject(fixedError('pipe_write_failed'));
        } else {
          resolve();
        }
      });
    });
  }

  function close() {
    if (!socket || socket.destroyed) {
      return Promise.resolve();
    }
    return new Promise((resolve) => {
      let settled = false;
      const finish = () => {
        if (settled) {
          return;
        }
        settled = true;
        clearTimeout(timer);
        resolve();
      };
      const timer = setTimeout(() => {
        try {
          socket.destroy();
        } catch {
          // Best-effort fixed-time shutdown.
        }
        finish();
      }, 2000);
      timer.unref();
      socket.once('close', finish);
      socket.end(finish);
    });
  }

  return Object.freeze({ connect, write, close });
}

function readRedirectedStdin(stdin = process.stdin) {
  if (stdin.isTTY) {
    return Promise.reject(fixedError('redirected_stdin_required'));
  }
  return new Promise((resolve, reject) => {
    let input = '';
    stdin.setEncoding('utf8');
    stdin.on('data', (chunk) => {
      input += chunk;
      if (input.length > 65536) {
        reject(fixedError('startup_input_too_large'));
        stdin.destroy();
      }
    });
    stdin.once('end', () => resolve(input));
    stdin.once('error', () => reject(fixedError('startup_input_failed')));
  });
}

async function runCli(dependencies = {}) {
  const stdin = dependencies.stdin || process.stdin;
  const stdout = dependencies.stdout || process.stdout;
  const stderr = dependencies.stderr || process.stderr;
  const netModule = dependencies.netModule || net;
  const argv = dependencies.argv || process.argv;
  const onFailureEmitted = typeof dependencies.onFailureEmitted === 'function'
    ? dependencies.onFailureEmitted
    : () => {};
  let failureEmitted = false;
  const emitFailure = (stage) => {
    if (failureEmitted) {
      return;
    }
    failureEmitted = true;
    try {
      onFailureEmitted();
    } catch {
      // A test-only observation hook cannot change the fixed output contract.
    }
    stderr.write(formatCliFailure(stage));
    process.exitCode = 1;
  };
  if (argv.length !== 2) {
    emitFailure(CLI_FAILURE_STAGE.args);
    return;
  }

  let bridge;
  let shuttingDown = false;
  const shutdown = async (failed, stage = CLI_FAILURE_STAGE.internal) => {
    if (shuttingDown) {
      return;
    }
    shuttingDown = true;
    let shutdownFailed = false;
    if (bridge) {
      try {
        await bridge.stop();
      } catch {
        shutdownFailed = true;
      }
    }
    if (failed || shutdownFailed) {
      emitFailure(failed ? stage : CLI_FAILURE_STAGE.shutdown);
    } else {
      stdout.write(`${FIXED_STATUS.stopped}\n`);
    }
  };
  const signalHandler = () => {
    void shutdown(false).catch(() => emitFailure(CLI_FAILURE_STAGE.internal));
  };
  process.once('SIGINT', signalHandler);
  process.once('SIGTERM', signalHandler);

  let stage = CLI_FAILURE_STAGE.stdinRead;
  try {
    const startupInput = await readRedirectedStdin(stdin);
    stage = CLI_FAILURE_STAGE.startupParse;
    let config;
    try {
      config = parseStartupLine(startupInput);
    } catch (error) {
      stage = getStartupFailureStage(error);
      throw error;
    }
    stage = CLI_FAILURE_STAGE.pipeCreate;
    const sink = createNamedPipeSink(config.pipeName, netModule);
    stage = CLI_FAILURE_STAGE.pipeConnect;
    await sink.connect();
    stage = CLI_FAILURE_STAGE.sdkLoad;
    const sdk = dependencies.sdk || require('@larksuiteoapi/node-sdk');
    stage = CLI_FAILURE_STAGE.bridgeCreate;
    bridge = createFeishuEventBridge({
      sdk,
      sink,
      appId: config.appId,
      appSecret: config.appSecret,
      handshakeToken: config.handshakeToken,
      queueCapacity: config.queueCapacity,
      onTerminal: () => {
        void shutdown(true, CLI_FAILURE_STAGE.pipeRuntime)
          .catch(() => emitFailure(CLI_FAILURE_STAGE.internal));
      },
    });
    stage = CLI_FAILURE_STAGE.bridgeStart;
    await bridge.start();
    stdout.write(`${FIXED_STATUS.started}\n`);
  } catch {
    await shutdown(true, stage);
  }
}

module.exports = Object.freeze({
  EVENT_KEYS,
  FIXED_STATUS,
  CLI_FAILURE_STAGE,
  createFeishuEventBridge,
  createNamedPipeSink,
  formatCliFailure,
  getStartupFailureStage,
  parseStartupLine,
  readRedirectedStdin,
  runCli,
});

if (require.main === module) {
  let failureEmitted = false;
  const emergencyFailure = () => {
    if (!failureEmitted) {
      failureEmitted = true;
      try {
        process.stderr.write(formatCliFailure(CLI_FAILURE_STAGE.internal));
      } catch {
        // The process still exits without exposing an exception or local path.
      }
    }
    process.exit(1);
  };
  process.once('uncaughtException', emergencyFailure);
  process.once('unhandledRejection', emergencyFailure);
  void runCli({ onFailureEmitted: () => { failureEmitted = true; } })
    .catch(emergencyFailure);
}
