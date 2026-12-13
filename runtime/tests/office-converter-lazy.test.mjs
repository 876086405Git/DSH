import assert from 'node:assert/strict';
import { mkdtemp, rm } from 'node:fs/promises';
import { registerHooks } from 'node:module';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import test from 'node:test';
import { pathToFileURL } from 'node:url';

const prefix = process.env.DSH_TEST_PREFIX ?? process.env.DSH_PREFIX;
test('Office Kit 挂载和预先取消不加载引擎，首次真实请求失败可重试', {
  skip: !prefix && '请设置 DSH_PREFIX 指向已准备的 0.3 引擎',
}, async () => {
  let lookups = 0;
  const hook = registerHooks({
    resolve(specifier, context, next) {
      if (specifier === '@deepseek-ai/libreoffice-kit') {
        lookups++;
        const error = new Error('test: conversion engine is not installed');
        error.code = 'ERR_MODULE_NOT_FOUND';
        throw error;
      }
      return next(specifier, context);
    },
  });
  let ctx;
  const directory = await mkdtemp(join(tmpdir(), 'dsh-office-lazy-'));
  try {
    const packages = join(resolve(prefix), 'node_modules/@deepseek-ai');
    const load = name => import(pathToFileURL(join(packages, name, 'lib/index.js')));
    const [{ Context }, { OfficeKit, Config }] = await Promise.all(['cordis', 'dsh-office-kit'].map(load));
    ctx = new Context();
    const service = new OfficeKit(ctx, Config({ outputDirectory: directory }));
    assert.equal(lookups, 0, 'mounting does not resolve the native conversion engine');
    let reads = 0;
    const request = {
      extension: 'docx', priority: 'foreground',
      source: {
        key: 'lazy-source', version: 'v1', bytes: 4,
        async read(signal) {
          signal.throwIfAborted();
          reads++;
          return { version: 'v1', bytes: Buffer.from('test') };
        },
      },
    };
    const reason = new Error('取消预览');
    await assert.rejects(service.convert(request, AbortSignal.abort(reason)), error => error === reason);
    assert.equal(reads, 0);
    assert.equal(lookups, 0, 'pre-aborted requests do not load the engine');
    for (const attempt of [1, 2]) {
      await assert.rejects(service.convert(request, new AbortController().signal), error => error.code === 'unavailable');
      assert.equal(lookups, attempt, 'a missing engine is retried by a later explicit request');
      assert.equal(reads, attempt, 'the actual conversion queue re-reads the requested source');
    }
  } finally {
    await ctx?.fiber.dispose();
    hook.deregister();
    await rm(directory, { recursive: true, force: true });
  }
});
