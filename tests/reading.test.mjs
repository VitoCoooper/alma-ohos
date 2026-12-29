import { readFileSync } from 'node:fs'
import { stripTypeScriptTypes } from 'node:module'
import assert from 'node:assert/strict'
import test from 'node:test'

const source = readFileSync(new URL('../entry/src/main/ets/pages/Index.ets', import.meta.url), 'utf8')
const methods = source.match(/  private (?:captureReading|bottom)\(\)[\s\S]*?\n  \}/g)
const { Chat } = await import('data:text/javascript,' + encodeURIComponent(stripTypeScriptTypes(`
  const visible = row => !row.hidden
  const LengthMetrics = { vp: n => n }
  const ScrollAlign = { START: 'start' }
  const Edge = { Bottom: 'bottom' }
  export class Chat {
    current = { id: 'test' }
    bottomTimer = -1
    messages = [{id: 'a'}, {id: 'hidden', hidden: true}, {id: 'b'}]
    earlier = 40
    firstVisible = 2
    moves = []
    scroller = {
      getItemRect: () => ({ y: -67 }),
      scrollEdge: edge => this.moves.push(edge),
      scrollToIndex: (...args) => this.moves.push(args)
    }
    ${methods.join('\n')}
  }
`)))

test('reconnect restores the same visible message after paging and preserves its pixel offset', async () => {
  const chat = new Chat()
  chat.follow = false
  chat.reading = chat.captureReading()
  assert.equal(chat.reading.id, 'b')
  chat.earlier = 0
  chat.messages.unshift({ id: 'older' }, { id: 'older2' })
  chat.messages.push({ id: 'new' })
  chat.bottom()
  await new Promise(resolve => setTimeout(resolve, 45))
  assert.deepEqual(chat.moves, [[3, false, 'start', { extraOffset: 67 }]])
  chat.bottom()
  assert.equal(chat.bottomTimer, -1)
})

test('scrolling up cancels a pending jump and returning to the bottom resumes following', async () => {
  const chat = new Chat()
  chat.follow = true
  assert.equal(chat.captureReading(), undefined)
  chat.bottom()
  chat.follow = false
  await new Promise(resolve => setTimeout(resolve, 45))
  assert.deepEqual(chat.moves, [])
  chat.follow = true
  chat.bottom()
  chat.bottom()
  await new Promise(resolve => setTimeout(resolve, 45))
  assert.deepEqual(chat.moves, ['bottom'])
})
