import { cryptoFramework as crypto } from '@kit.CryptoArchitectureKit'
import util from '@ohos.util'

const codec = new util.Base64Helper()
const label = 'alma-relay-e2e/v1'

export function bytes(s: string): Uint8Array {
  return util.TextEncoder.create().encodeInto(s)
}

export function stringOf(data: Uint8Array): string {
  return util.TextDecoder.create('utf-8').decodeToString(data)
}

export function encode(data: Uint8Array): string {
  return codec.encodeToStringSync(data, util.Type.BASIC_URL_SAFE).replace(/=+$/, '')
}

export function decode(s: string): Uint8Array {
  return codec.decodeSync(s, util.Type.BASIC_URL_SAFE)
}

export function join(chunks: Uint8Array[]): Uint8Array {
  let length = 0
  for (const chunk of chunks) length += chunk.length
  const result = new Uint8Array(length)
  let offset = 0
  for (const chunk of chunks) {
    result.set(chunk, offset)
    offset += chunk.length
  }
  return result
}

function derive(key: Uint8Array, salt: Uint8Array, info: Uint8Array, keySize: number): Uint8Array {
  const spec: crypto.HKDFSpec = { algName: 'HKDF', key, salt, info, keySize }
  return crypto.createKdf('HKDF|SHA256').generateSecretSync(spec).data
}

export function route(code: string): string {
  return encode(derive(bytes(code), bytes(label + '/routing'), new Uint8Array(0), 16))
}

interface Hello {
  t: string
  epk: string
  n: string
  cr: string
}

function aes(key: Uint8Array): crypto.SymKey {
  return crypto.createSymKeyGenerator('AES256').convertKeySync({ data: key })
}

function crypt(key: crypto.SymKey, iv: Uint8Array, input: Uint8Array, tag?: Uint8Array): Uint8Array {
  const params: crypto.GcmParamsSpec = {
    algName: 'GcmParamsSpec', iv: { data: iv }, aad: { data: new Uint8Array(0) },
    authTag: { data: tag ?? new Uint8Array(16) }
  }
  const cipher = crypto.createCipher('AES256|GCM|NoPadding')
  cipher.initSync(tag ? crypto.CryptoMode.DECRYPT_MODE : crypto.CryptoMode.ENCRYPT_MODE, key, params)
  return cipher.doFinalSync({ data: input }).data
}

export class Session {
  private generator = crypto.createAsyKeyGenerator('ECC256')
  private pair = this.generator.generateKeyPairSync()
  private spki = this.pair.pubKey.getEncoded().data
  private nonce = crypto.createRandom().generateRandomSync(16).data
  private tx?: crypto.SymKey
  private rx?: crypto.SymKey
  private outgoing: bigint = 0n
  private incoming: bigint = 0n

  hello(): string {
    return JSON.stringify({ t: 'hi', epk: encode(this.spki.slice(-65)), n: encode(this.nonce) })
  }

  confirm(raw: string, code: string): string {
    const hi = JSON.parse(raw) as Hello
    if (this.tx || hi.t !== 'hi') throw Error('handshake')
    const peer = decode(hi.epk)
    const nonce = decode(hi.n)
    if (peer.length !== 65 || peer[0] !== 4 || nonce.length !== 16) throw Error('peer')
    // Both keys are P-256. The wire carries only the uncompressed point.
    const pub = this.generator.convertKeySync({ data: join([this.spki.slice(0, -65), peer]) }, null).pubKey
    const secret = crypto.createKeyAgreement('ECC256').generateSecretSync(this.pair.priKey, pub).data
    const md = crypto.createMd('SHA256')
    md.updateSync({ data: join([bytes(label), this.spki.slice(-65), peer, this.nonce, nonce]) })
    const digest = md.digestSync().data
    const key = (purpose: string): Uint8Array => derive(secret, bytes(code), join([bytes(purpose + '|'), digest]), 32)
    const proof = decode(hi.cr)
    const expected = key('confirm-r')
    let diff = proof.length ^ expected.length
    for (let i = 0; i < expected.length; i++) diff |= proof[i] ^ expected[i]
    if (diff !== 0) throw Error('auth')
    this.tx = aes(key('c2s'))
    this.rx = aes(key('s2c'))
    return JSON.stringify({ t: 'ok', ci: encode(key('confirm-i')) })
  }

  seal(text: string): ArrayBuffer {
    if (!this.tx) throw Error('handshake')
    const iv = new Uint8Array(12)
    new DataView(iv.buffer).setBigUint64(4, this.outgoing++)
    return join([iv, crypt(this.tx, iv, bytes(text))]).buffer as ArrayBuffer
  }

  open(buffer: ArrayBuffer): string {
    if (!this.rx || buffer.byteLength < 28) throw Error('frame')
    const seq = new DataView(buffer).getBigUint64(4)
    if (seq < this.incoming) return ''
    const frame = new Uint8Array(buffer)
    const data = crypt(this.rx, frame.slice(0, 12), frame.slice(12, -16), frame.slice(-16))
    this.incoming = seq + 1n
    return stringOf(data)
  }
}
