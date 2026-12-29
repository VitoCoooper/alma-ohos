import { http, webSocket } from '@kit.NetworkKit'
import { PairingOffer, ThreadEvent } from './Protocol'
import { Session, bytes, stringOf, join, encode, decode, route } from './Crypto'

interface Frame {
  t: string
  id: string
  path?: string
  method?: string
  headers?: Record<string, string>
  status?: number
  b?: string
  s?: string
}

export class Validation {
  tag: string = ''
  unchanged: boolean = false
}

export const MAX_DOWNLOAD = 20 * 1024 * 1024

interface Pending {
  binary: boolean
  size: number
  expected?: number
  validation?: Validation
  status: number
  chunks: Uint8Array[]
  resolve: (value: string | Uint8Array) => void
  reject: (reason: Error) => void
  timer: number
}

export class Backend {
  private socket = webSocket.createWebSocket()
  private session?: Session
  private pending = new Map<string, Pending>()
  private streams = new Map<string, (raw: string) => void>()
  private direct = new Map<string, webSocket.WebSocket>()
  private counter = 0
  private closed = false
  private timer: number = -1
  private ready: () => void = () => {}
  private fail: (err: Error) => void = () => {}
  onEvent: (event: ThreadEvent) => void = () => {}
  onDisconnect: () => void = () => {}

  private offer: PairingOffer

  constructor(offer: PairingOffer) {
    this.offer = offer
  }

  connect(): Promise<void> {
    return new Promise<void>((resolve, reject) => {
      this.ready = resolve
      this.fail = reject
      let endpoint = this.offer.target.replace(/^http/i, 'ws')
      if (this.offer.code) {
        this.session = new Session()
        endpoint += '/c/' + route(this.offer.code) + '/__alma_e2e__'
      } else {
        endpoint += '/ws/threads'
      }
      this.timer = setTimeout(() => this.close(), 25000)
      this.socket.on('open', error => {
        if (error) return this.close()
        if (this.session) this.write(this.session.hello()).catch(() => this.close())
        else this.connected()
      })
      this.socket.on('message', (error, data) => {
        if (this.closed) return
        if (error) return this.close()
        try {
          this.receive(data)
        } catch {
          this.close()
        }
      })
      this.socket.on('close', () => this.close())
      this.socket.on('error', () => this.close())
      this.socket.connect(endpoint).then(ok => {
        if (!ok) this.close()
      }).catch(() => this.close())
    })
  }

  private connected(): void {
    clearTimeout(this.timer)
    this.ready()
  }

  private async write(data: string | ArrayBuffer): Promise<void> {
    if (this.closed || !await this.socket.send(data)) throw Error('send')
  }

  private async frame(frame: Frame): Promise<void> {
    if (!this.session) throw Error('relay')
    await this.write(this.session.seal(JSON.stringify(frame)))
  }

  private receive(data: string | ArrayBuffer): void {
    if (!this.session) {
      this.event(typeof data === 'string' ? data : stringOf(new Uint8Array(data)))
      return
    }
    if (typeof data === 'string') {
      this.write(this.session.confirm(data, this.offer.code))
        .then(() => this.frame({ t: 'wopen', id: 'chat', path: '/ws/threads' }))
        .catch(() => this.close())
      return
    }
    const raw = this.session.open(data)
    if (!raw) return
    const f = JSON.parse(raw) as Frame
    if (f.id?.startsWith('stream')) {
      if (f.t === 'wmsg') this.streams.get(f.id)?.(f.s ?? stringOf(decode(f.b ?? '')))
      if (['werr', 'wclose', 'wclosed'].includes(f.t)) this.drop(f.id)
      return
    }
    if (f.t === 'wopened' && f.id === 'chat') this.connected()
    if (f.t === 'wmsg' && f.id === 'chat') this.event(f.s ?? stringOf(decode(f.b ?? '')))
    if (f.t === 'werr' || f.t === 'wclose' || f.t === 'wclosed') this.close()
    const call = this.pending.get(f.id)
    if (!call) return
    if (f.t === 'hres') {
      call.status = f.status ?? 200
      if (call.binary) {
        const length = f.headers?.['content-length'] ?? f.headers?.['Content-Length']
        if (length && !f.headers?.['content-encoding']) call.expected = Number(length)
      }
      if (call.validation && call.status === 200) call.validation.tag = f.headers?.['etag'] ?? ''
    }
    if (f.t === 'hchunk' && f.b) {
      const chunk = decode(f.b)
      call.size += chunk.length
      if (call.binary && call.size > MAX_DOWNLOAD) {
        clearTimeout(call.timer)
        this.pending.delete(f.id)
        call.reject(Error('limit'))
        return
      }
      call.chunks.push(chunk)
    }
    if (f.t === 'hend' || f.t === 'herr') {
      clearTimeout(call.timer)
      this.pending.delete(f.id)
      if (f.t === 'hend' && call.status === 304 && call.validation?.tag) {
        call.validation.unchanged = true
        call.resolve('')
      } else if (call.binary) {
        if (f.t === 'hend' && call.status === 200 && (call.expected === undefined || call.expected === call.size)) {
          call.resolve(join(call.chunks))
        } else call.reject(Error('response'))
      } else if (f.t === 'hend' && call.status >= 200 && call.status < 300) call.resolve(stringOf(join(call.chunks)))
      else call.reject(Error('response'))
    }
  }

  listen(path: string, receive: (raw: string) => void): () => void {
    const id = 'stream' + (++this.counter)
    this.streams.set(id, receive)
    if (this.session) {
      this.frame({ t: 'wopen', id, path }).catch(() => this.drop(id))
    } else {
      const socket = webSocket.createWebSocket()
      this.direct.set(id, socket)
      socket.on('message', (err, data) => {
        if (err) this.drop(id)
        else this.streams.get(id)?.(typeof data === 'string' ? data : stringOf(new Uint8Array(data)))
      })
      socket.on('error', () => this.drop(id))
      socket.on('close', () => this.drop(id))
      socket.connect(this.offer.target.replace(/^http/i, 'ws') + path).then(ok => {
        if (!ok) this.drop(id)
      }).catch(() => this.drop(id))
    }
    return () => {
      if (!this.streams.delete(id)) return
      if (this.session) this.frame({ t: 'wclose', id }).catch(() => {})
      this.direct.get(id)?.close().catch(() => {})
      this.direct.delete(id)
    }
  }

  private drop(id: string): void {
    const notify = this.streams.get(id)
    this.streams.delete(id)
    this.direct.delete(id)
    notify?.('')
  }

  private event(raw: string): void {
    const event = JSON.parse(raw) as ThreadEvent
    if (event.type && event.data) this.onEvent(event)
  }

  async send(text: string): Promise<void> {
    if (this.session) await this.frame({ t: 'wmsg', id: 'chat', s: text })
    else await this.write(text)
  }

  async request(path: string, body?: string, method: http.RequestMethod = body ? http.RequestMethod.POST : http.RequestMethod.GET,
    validation?: Validation): Promise<string> {
    return await this.transfer(path, method, false, body, validation) as string
  }

  async download(path: string): Promise<Uint8Array> {
    return await this.transfer(path, http.RequestMethod.GET, true) as Uint8Array
  }

  private async transfer(path: string, method: http.RequestMethod, binary: boolean, body?: string,
    validation?: Validation): Promise<string | Uint8Array> {
    if (this.closed) throw Error('closed')
    const headers: Record<string, string> = { 'Content-Type': 'application/json' }
    if (validation?.tag) {
      headers['If-None-Match'] = validation.tag
      headers['Cache-Control'] = 'max-age=0'
    }
    if (!this.session) {
      const client = http.createHttp()
      try {
        const r = await client.request(this.offer.target + path, {
          method, header: headers, extraData: body, expectDataType: binary ? http.HttpDataType.ARRAY_BUFFER : http.HttpDataType.STRING,
          maxLimit: binary ? MAX_DOWNLOAD : undefined, usingCache: !binary
        })
        if (binary) {
          if (r.responseCode !== 200 || !(r.result instanceof ArrayBuffer)) throw Error('response')
          return new Uint8Array(r.result)
        }
        if (r.responseCode === 304 && validation?.tag) {
          validation.unchanged = true
          return ''
        }
        if (validation) {
          const fields = r.header as Record<string, string>
          validation.tag = fields['etag'] ?? fields['ETag'] ?? ''
        }
        if (r.responseCode < 200 || r.responseCode >= 300) throw Error('response')
        return r.result as string
      } finally {
        client.destroy()
      }
    }
    const id = String(++this.counter)
    return new Promise<string | Uint8Array>((resolve, reject) => {
      const timeout = (): void => {
        this.pending.delete(id)
        reject(Error('request'))
      }
      const timer = setTimeout(timeout, 30000)
      this.pending.set(id, { binary, size: 0, status: 0, chunks: [], validation, resolve, reject, timer })
      this.frame({ t: 'hreq', id, path, method, headers, b: body ? encode(bytes(body)) : undefined })
        .catch(() => {
          clearTimeout(timer)
          timeout()
        })
    })
  }

  close(): void {
    if (this.closed) return
    this.closed = true
    clearTimeout(this.timer)
    this.fail(Error('closed'))
    this.pending.forEach((call: Pending) => {
      clearTimeout(call.timer)
      call.reject(Error('closed'))
    })
    this.pending.clear()
    this.streams.clear()
    this.direct.forEach((socket: webSocket.WebSocket) => { socket.close().catch(() => {}) })
    this.direct.clear()
    this.socket.close().catch(() => {})
    this.onDisconnect()
  }
}
