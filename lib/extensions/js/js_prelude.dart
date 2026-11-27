/// Version of the API [jsPrelude] gives extensions. Bump it on any breaking
/// change, and keep accepting older versions only through explicit shims.
const jsExtensionApiVersion = 1;

/// Evaluated before an extension's bundle. It defines the globals extensions
/// use (`registerExtension`, `SourceError`, `UserError`) and the message
/// protocol [JsExtension] speaks with the engine:
///
/// - Dart calls `__senpwai_invoke`, `__senpwai_settle` and `__senpwai_cancel`
///   with a JSON string.
/// - JS posts `host` requests, call `result`s, `log` lines and the
///   `registered` source list.
///
/// Host primitives are reached through the per-call `ctx` so every request
/// carries the call it belongs to, which is what scopes cancellation.
const jsPrelude = r'''
(() => {
  const post = globalThis.__post;
  delete globalThis.__post;
  const send = (message) => post(JSON.stringify(message));

  class SourceError extends Error {
    constructor(message, metadata) {
      super(message);
      this.name = 'SourceError';
      this.metadata = metadata ?? {};
    }
  }

  class UserError extends Error {
    constructor(title, description) {
      super(title);
      this.name = 'UserError';
      this.title = title;
      this.description = description ?? '';
    }
  }

  class CancelledError extends Error {
    constructor(message) {
      super(message ?? 'Cancelled');
      this.name = 'CancelledError';
    }
  }

  // A failure the host raised. Rethrowing it unchanged lets the host report
  // its original error, e.g. an offline or retryable network failure.
  class HostError extends Error {
    constructor(message, ref) {
      super(message);
      this.name = 'HostError';
      this.hostRef = ref;
    }
  }

  const pending = new Map();
  const cancelled = new Set();
  let nextRequest = 1;
  let registered = null;

  const request = (call, op, args) => {
    if (cancelled.has(call)) return Promise.reject(new CancelledError());
    const id = nextRequest++;
    return new Promise((resolve, reject) => {
      pending.set(id, { resolve, reject });
      send({ type: 'host', id, call, op, args });
    });
  };

  class Element {
    constructor(call, raw) {
      this._call = call;
      this._node = raw.node;
      this.text = raw.text;
      this.attrs = raw.attrs;
      this.html = raw.html;
      this.fields = raw.fields;
    }

    attr(name) {
      return this.attrs[name] ?? null;
    }

    // Field specs: 'sel' (text of the first match), '@attr' (own attribute),
    // 'sel@attr', and the pseudo attributes '@text' and '@html'.
    async select(selector, options = {}) {
      const rows = await request(this._call, 'html.select', {
        node: this._node,
        selector,
        fields: options.fields ?? {},
        html: options.html === true,
      });
      return rows.map((row) => new Element(this._call, row));
    }

    async selectFirst(selector, options = {}) {
      const rows = await request(this._call, 'html.select', {
        node: this._node,
        selector,
        fields: options.fields ?? {},
        html: options.html === true,
        first: true,
      });
      return rows.length ? new Element(this._call, rows[0]) : null;
    }
  }

  const context = (call, settings) => {
    const http = {
      // Options: url, method, headers, query, body (string), form, json,
      // responseType ('text' | 'json'), cache ('none' | 'liveSearch' |
      // 'catalogue' | 'reference'), cookies (boolean), allowErrorStatus.
      async request(options) {
        const response = await request(call, 'http', {
          ...options,
          json: options.json === undefined ? undefined : JSON.stringify(options.json),
        });
        if (options.responseType === 'json') {
          response.body = JSON.parse(response.body);
        }
        return response;
      },
      get: (url, options = {}) => http.request({ ...options, url, method: 'GET' }),
      post: (url, options = {}) => http.request({ ...options, url, method: 'POST' }),
    };
    const log = (level) => (message, metadata) =>
      send({ type: 'log', call, level, message: String(message), metadata: metadata ?? {} });
    return Object.freeze({
      settings: Object.freeze({ ...settings }),
      http: Object.freeze(http),
      html: Object.freeze({
        async parse(text) {
          const node = await request(call, 'html.parse', { text });
          return new Element(call, { node, text: '', attrs: {}, fields: {} });
        },
      }),
      crypto: Object.freeze({
        // algorithm: 'md5' | 'sha1' | 'sha256' | 'sha512'. Returns hex.
        digest: (algorithm, text) => request(call, 'crypto.digest', { algorithm, text }),
        // mode: 'cbc' | 'ctr' | 'gcm'; key, iv and data are base64. Returns
        // the plaintext decoded as UTF-8.
        aesDecrypt: (options) => request(call, 'crypto.aesDecrypt', options),
      }),
      media: Object.freeze({
        // Returns { title, season, episode, resolution, audio } per name,
        // with null for whatever a name does not reveal.
        parseFileNames: (names) => request(call, 'media.parseFileNames', { names }),
      }),
      sleep: (milliseconds) => request(call, 'sleep', { milliseconds }),
      get cancelled() {
        return cancelled.has(call);
      },
      log: Object.freeze({
        fine: log('fine'),
        info: log('info'),
        warning: log('warning'),
      }),
    });
  };

  // Error objects are script-controlled (getters, odd types), so describing
  // one must never throw.
  const describe = (error) => {
    try {
      if (error instanceof UserError) {
        return { kind: 'user', title: String(error.title), description: String(error.description) };
      }
      if (error instanceof HostError || error instanceof CancelledError) {
        return {
          kind: error instanceof CancelledError ? 'cancelled' : 'host',
          ref: error.hostRef,
          message: String(error.message),
        };
      }
      const value = error instanceof Error ? error : new Error(String(error));
      return {
        kind: 'source',
        name: String(value.name),
        message: String(value.message),
        stack: String(value.stack ?? ''),
        metadata: value.metadata ?? {},
      };
    } catch (_) {
      return { kind: 'source', message: 'The extension threw an unreadable error' };
    }
  };

  const finish = (call, message) => {
    cancelled.delete(call);
    try {
      send({ type: 'result', call, ...message });
      return;
    } catch (error) {
      message = { ok: false, error: describe(error) };
    }
    try {
      send({ type: 'result', call, ...message });
    } catch (_) {
      send({
        type: 'result',
        call,
        ok: false,
        error: { kind: 'source', message: 'The extension returned a value that is not JSON' },
      });
    }
  };

  Object.defineProperties(globalThis, {
    SourceError: { value: SourceError },
    UserError: { value: UserError },
    registerExtension: {
      value(definition) {
        if (registered) throw new Error('registerExtension was already called');
        if (!definition || typeof definition.sources !== 'object') {
          throw new TypeError('registerExtension expects { sources: { id: source } }');
        }
        registered = definition;
        send({
          type: 'registered',
          sources: Object.fromEntries(
            Object.entries(definition.sources).map(([id, source]) => [
              id,
              Object.keys(source).filter((key) => typeof source[key] === 'function'),
            ]),
          ),
        });
      },
    },
    __senpwai_invoke: {
      value(json) {
        const { call, source, op, args, settings } = JSON.parse(json);
        Promise.resolve()
          .then(() => {
            const implementation = registered?.sources?.[source];
            const operation = implementation?.[op];
            if (typeof operation !== 'function') {
              throw new SourceError(`Source ${source} does not implement ${op}`);
            }
            return operation.call(implementation, ...args, context(call, settings));
          })
          .then(
            (value) => finish(call, { ok: true, value: value ?? null }),
            (error) => finish(call, { ok: false, error: describe(error) }),
          )
          .catch(() => {});
      },
    },
    __senpwai_settle: {
      value(json) {
        const { id, ok, value, error } = JSON.parse(json);
        const entry = pending.get(id);
        if (!entry) return;
        pending.delete(id);
        if (ok) {
          entry.resolve(value);
        } else if (error.cancelled) {
          const cancellation = new CancelledError(error.message);
          cancellation.hostRef = error.ref;
          entry.reject(cancellation);
        } else {
          entry.reject(new HostError(error.message, error.ref));
        }
      },
    },
    __senpwai_cancel: {
      value(json) {
        cancelled.add(JSON.parse(json).call);
      },
    },
  });
})();
''';
