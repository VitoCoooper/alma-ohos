import { readFileSync } from 'node:fs'
import { stripTypeScriptTypes } from 'node:module'
import assert from 'node:assert/strict'
import test from 'node:test'

const source = readFileSync(new URL('../entry/src/main/ets/Backend.ets', import.meta.url), 'utf8')
const { Backend, http } = await import('data:text/javascript,' + encodeURIComponent(stripTypeScriptTypes(
  source.replace(/^import .*$/gm, '') + `
  const webSocket = { createWebSocket: () => ({ send: async () => true }) }
  export const http = { RequestMethod: { GET: 'GET' }, HttpDataType: { ARRAY_BUFFER: 1, STRING: 2 } }
  const decode = value => Buffer.from(value, 'base64url')
  const join = chunks => new Uint8Array(Buffer.concat(chunks))
  const stringOf = value => Buffer.from(value).toString()
`)))

test('direct downloads preserve bytes and reject partial responses', async () => {
  const api = new Backend({ target: 'http://localhost' })
  const data = Uint8Array.of(0, 255, 128, 1)
  for (const responseCode of [200, 206, 404]) {
    http.createHttp = () => ({
      request: async (_, options) => {
        assert.equal(options.expectDataType, http.HttpDataType.ARRAY_BUFFER)
        return { responseCode, result: data.buffer }
      },
      destroy() {}
    })
    const result = api.download('/test')
    if (responseCode === 200) assert.deepEqual(await result, data)
    else await assert.rejects(result, /response/)
  }
})

test('relay keeps binary chunks separate from concurrent text and discards interrupted files', async () => {
  const api = new Backend({})
  api.session = { seal: x => x, open: x => JSON.stringify(x) }
  const file = api.download('/file')
  const text = api.request('/text')
  const failed = api.download('/expired')
  for (const id of ['1', '2', '3']) api.receive({ id, t: 'hres', status: 200 })
  api.receive({ id: '1', t: 'hchunk', b: '_wA' })
  api.receive({ id: '2', t: 'hchunk', b: 'b2s' })
  api.receive({ id: '3', t: 'hchunk', b: '_wA' })
  api.receive({ id: '1', t: 'hchunk', b: 'gA' })
  api.receive({ id: '3', t: 'herr' })
  api.receive({ id: '2', t: 'hend' })
  api.receive({ id: '1', t: 'hend' })
  await assert.rejects(failed, /response/)
  assert.deepEqual(await file, Uint8Array.of(255, 0, 128))
  assert.equal(await text, 'ok')
  assert.equal(api.pending.size, 0)
})

test('relay rejects a truncated body even with a successful end frame', async () => {
  const api = new Backend({})
  api.session = { seal: x => x, open: x => JSON.stringify(x) }
  const file = api.download('/file')
  api.receive({ id: '1', t: 'hres', status: 200, headers: { 'content-length': '3' } })
  api.receive({ id: '1', t: 'hchunk', b: '_wA' })
  api.receive({ id: '1', t: 'hend' })
  await assert.rejects(file, /response/)
})

test('external preview reads the saved file and grants only the cached copy', async () => {
  const source = readFileSync(new URL('../entry/src/main/ets/Attachments.ets', import.meta.url), 'utf8')
  const method = source.match(/  private async openSaved\([\s\S]*?\n  \}/)[0]
  const calls = []
  const fs = {
    OpenMode: { READ_ONLY: 1 },
    mkdir: async () => {},
    open: async (uri, mode) => {
      assert.equal(uri, 'file://docs/test.pdf')
      assert.equal(mode, 1)
      return { fd: 7 }
    },
    copyFile: async (fd, path) => calls.push([fd, path]),
    close: async file => calls.push(file.fd)
  }
  const Preview = new Function('fs', 'fileUri', 'types', 'wantConstant',
    'return ' + stripTypeScriptTypes('class Preview {' + method + '}'))(
      fs, { getUriFromPath: p => 'file://app' + p }, { pdf: 'application/pdf' },
      { Flags: { FLAG_AUTH_READ_URI_PERMISSION: 1 } })
  const context = { cacheDir: '/cache', startAbility: async want => calls.push(want) }
  const open = () => new Preview().openSaved(context, 'file://docs/test.pdf', 'test.pdf')
  await open()
  const [[fd, path], closed, want] = calls
  assert.equal(fd, 7)
  assert.match(path, /^\/cache\/preview-\d+\/test\.pdf$/)
  assert.equal(closed, fd)
  assert.deepEqual(want, { action: 'ohos.want.action.viewData', uri: 'file://app' + path,
    type: 'application/pdf', flags: 1 })
  calls.length = 0
  fs.copyFile = async () => { throw Error('copy') }
  await assert.rejects(open, /copy/)
  assert.deepEqual(calls, [7])
})
