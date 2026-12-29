import { readFileSync } from 'node:fs'
import { stripTypeScriptTypes } from 'node:module'
import assert from 'node:assert/strict'
import test from 'node:test'

const path = new URL('../entry/src/main/ets/Protocol.ets', import.meta.url)
const js = stripTypeScriptTypes(readFileSync(path, 'utf8'))
const { chatPreview, previewRows, chatRowKey, replyFiles, downloadRoute, MarkdownTail, threadList, mergeTail, groupChats, phonePrefs, desktopPrefs, settingsPatch, expandTools, connectionInfo, parseLink, reconnectDelay, generate, applyEvent, messageText, messageGroups, toolLabel, toolSections, inlineImage, attachmentDetail, modelGroups, modelName, levels, speeds, modelChange, speedChange, prepend, moveThread, markdown, tableColumns, tableTsv, inlineRuns, blockGap, codeRuns, dayPath, groupOf, paneTitle, mergeItems, filePath, activityGroups, activitySummary, parsePrompt, promptKeys } = await import('data:text/javascript,' + encodeURIComponent(js))

test('pairing links preserve proxy paths and plus signs, reject missing keys', () => {
  assert.deepEqual(parseLink('alma://connect?u=https%3A%2F%2Fexample.org%2Frelay%2F&e2e=1&k=a+b'),
    { target: 'https://example.org/relay', code: 'a+b' })
  assert.equal(parseLink('alma://connect?u=http://example.org/c/demo').code, '')
  for (const url of ['file:///x', 'https://example.org&e2e=1', 'https://example.org&k=x', '%zz']) {
    assert.throws(() => parseLink('alma://connect?u=' + url))
  }
})

test('generate_response uses the thread model and Android text part', () => {
  const r = JSON.parse(generate({ id: 'one', model: 'demo' }, '你好', 'Asia/Shanghai'))
  assert.equal(r.type, 'generate_response')
  assert.equal(r.data.threadId, 'one')
  assert.equal(r.data.model, 'demo')
  assert.deepEqual(r.data.enabledMCPServerIds, [])
  assert.equal(r.data.userMessage.parts[0].text, '你好')
})

test('history, live additions, duplicate deltas and final sync', () => {
  let rows = [{ id: 'a', message: { role: 'user', parts: [{ type: 'text', text: '你好' }] } }]
  const seen = new Map()
  const emit = (type, data) => { rows = applyEvent(rows, { type, data }, seen) }
  emit('message_added', { id: 'b', message: { role: 'assistant', parts: [] } })
  const deltas = [
    { seq: 1, type: 'part_add', part: { type: 'text', text: '你' } },
    { seq: 2, type: 'text_append', partIndex: 0, text: '好！' }
  ]
  for (let i = 0; i < 2; i++) emit('message_delta', { messageId: 'b', deltas })
  assert.deepEqual(rows.map(messageText), ['你好', '你好！'])
  emit('message_sync', { id: 'b', message: { role: 'assistant', parts: [{ type: 'text', text: '已完成' }] } })
  assert.deepEqual(rows.map(messageText), ['你好', '已完成'])
})

test('earlier page keeps a live row when the anchor overlaps', () => {
  assert.deepEqual(prepend([{ id: 'a' }, { id: 'b' }], [{ id: 'b', live: true }]),
    [{ id: 'a' }, { id: 'b', live: true }])
})

test('thread_workspace_set moves only the selected thread and supports removing it from a project', () => {
  const rows = [{ id: 'one', workspaceId: 'old' }, { id: 'two', workspaceId: 'old' }]
  moveThread(rows, { id: 'one', workspaceId: 'new' })
  assert.deepEqual(rows.map(t => t.workspaceId), ['new', 'old'])
  moveThread(rows, { id: 'one', workspaceId: null })
  assert.equal(rows[0].workspaceId, undefined)
})

test('chat renders headings, pipe tables, code and unfinished streamed fences', () => {
  const blocks = markdown('# 示例\n\n| 路由 | p95 |\n| :--- | ---: |\n| / | 42 |\n```ts\n# literal\n\n```\n结束')
  assert.deepEqual(blocks.map(b => b.kind), ['title', 'table', 'code', 'text'])
  assert.deepEqual(blocks[1].rows, [['路由', 'p95'], ['/', '42']])
  assert.equal(blocks[2].text, '# literal\n')
  assert.equal(markdown('```js\na | b')[0].text, 'a | b')
  assert.equal(markdown('a | b\ntext')[0].kind, 'text')
})

test('Today windows cross year boundaries using phone local time', () => {
  const now = new Date(2027, 0, 1, 0, 20)
  assert.match(dayPath(0, now), /date=2027-01-01&days=1&tz=/)
  assert.match(dayPath(1, now), /date=2026-12-31&days=1/)
  assert.match(dayPath(2, now), /date=2026-12-30&days=7/)
  assert.equal(now.getDate(), 1)
})

test('herdr uses tab label and upserts items without duplicating live tool calls', () => {
  assert.deepEqual(['blocked','working','done','idle'].map(groupOf), ['需要你','工作中','已处理','已处理'])
  assert.equal(paneTitle({tab_id:'x',label:'old'}, {tabs:[{tab_id:'x',label:'renamed'}]}), 'renamed')
  const tool = {id:'t',kind:'tool',tool:{name:'Read'}}
  const rows = mergeItems([], [tool, {id:'m',kind:'assistant',text:'A'}])
  const end = mergeItems(rows, [{...tool,tool:{name:'Read',done:true,result:'ok'}},{id:'m',kind:'assistant',text:'AB'}])
  assert.equal(end.length, 2)
  assert.equal(end[0].message.parts[0].output, 'ok')
  assert.equal(messageText(end[1]), 'AB')
})

test('tool result deltas resolve by toolCallId, duplicate additions are ignored', () => {
  const part = {type:'tool-Read',toolCallId:'c'}
  const rows = [{id:'m',message:{role:'assistant',parts:[part]}}]
  applyEvent(rows, {type:'message_delta',data:{messageId:'m',deltas:[
    {type:'part_add',seq:1,part:{...part}},
    {type:'part_update',seq:2,toolCallId:'c',updates:{input:{file:'test'}}},
    {type:'tool_output_set',seq:3,toolCallId:'c',state:'output-available',output:'done'}
  ]}},new Map())
  assert.equal(rows[0].message.parts.length,1)
  assert.equal(part.input.file,'test')
  assert.equal(part.output,'done')
})

test('file precedes message text and project paths stay relative', () => {
  const file = {type:'file',filename:'样例.txt',url:'data:text/plain;base64,YQ==',mediaType:'text/plain'}
  const request = JSON.parse(generate({id:'t'}, '摘要', 'Asia/Shanghai', [file]))
  assert.deepEqual(request.data.userMessage.parts, [file, {type:'text',text:'摘要'}])
  assert.equal(filePath('src\\a #?.ts'), 'src/a%20%23%3F.ts')
  for (const path of ['../file','/tmp/a','a/../b','a//b']) assert.throws(() => filePath(path))
})

test('assistant groups by local six-hour periods or calendar day', () => {
  const rows = [5,6,11,12,17,18].map(hour => ({at:new Date(2026,11,29,hour).toISOString()}))
  assert.deepEqual(activityGroups(rows,false).map(g => [g.title,g.rows.length]), [['凌晨',1],['上午',2],['下午',2],['晚上',1]])
  assert.equal(activityGroups(rows,true)[0].title,'2026-12-29')
  assert.equal(activitySummary({status:'blocked',summary:'选一个'}),'需要输入 · 选一个')
})

test('Agent single-choice card refuses a changed screen or ambiguous cursor', () => {
  const screen = '选择数据库？\n❯ 1. SQLite\n  2. Postgres'
  assert.deepEqual(parsePrompt(screen).options, ['SQLite', 'Postgres'])
  assert.deepEqual(promptKeys(screen, screen, 1), ['down', 'enter'])
  assert.deepEqual(promptKeys(screen, screen.replace('Postgres','其他'), 1), [])
  assert.equal(parsePrompt(screen.replace('❯','')), undefined)
  assert.equal(parsePrompt(screen.replace('SQLite','[ ] SQLite')), undefined)
  assert.equal(parsePrompt(screen.replace('  2.', '❯ 2.')), undefined)
})

test('short tables share exact pixels, wide columns wrap before local scrolling', () => {
  assert.deepEqual(tableColumns([310, 290, 240], 1206, 608), [432, 412, 362])
  assert.deepEqual(tableColumns([72, 500, 72], 357, 180), [72, 213, 72])
  assert.deepEqual(tableColumns([72, 72, 72], 280, 180), [94, 93, 93])
  assert.deepEqual(tableColumns([250, 300, 230], 357, 180), [180, 180, 180])
  assert.deepEqual(tableColumns([610], 357, 180), [357])
})

test('table keeps escaped pipes, cell styles, alignment and incomplete rows', () => {
  const [table] = markdown('| A | B | C |\n| :--- | :---: | ---: |\n| **x\\|y** | `v\\|2` | *a* |\n| short |')
  assert.deepEqual(table.align, ['left', 'center', 'right'])
  assert.deepEqual(table.rows[1].flatMap(inlineRuns), [
    { text: 'x|y', style: 'bold' }, { text: 'v|2', style: 'code' }, { text: 'a', style: 'italic' }
  ])
  assert.deepEqual(table.rows[2], ['short', '', ''])
  assert.equal(markdown('a | b\n-|-|-')[0].kind, 'text')
})

test('heading levels, paragraph breaks, soft and hard wraps and list indentation survive', () => {
  const blocks = markdown('# Top\n## Sub\nleft\nright  \nnext\\\nlast\n\nbody\n- one\n  continued\n  * child\n2) two')
  assert.deepEqual(blocks.map(b => b.kind), ['title', 'title', 'text', 'text', 'list', 'list', 'list'])
  assert.deepEqual(blocks.slice(0, 2).map(b => b.level), [1, 2])
  assert.equal(blocks[2].text, 'left right\nnext\nlast')
  assert.equal(blocks[4].text, 'one continued')
  assert.deepEqual(blocks.slice(4).map(b => b.marker), ['•', '◦', '2.'])
  assert.equal(blockGap(blocks[1], blocks[2]), 16)
  assert.equal(blockGap(blocks[3], blocks[4]), 3.6)
  assert.equal(blockGap(blocks[4], blocks[5]), 4.1)
})

test('code styles preserve copy text and leave unknown languages and large snippets plain', () => {
  const src = 'const s: string = "https://example.org"; // false\nlet ok = true'
  const [block] = markdown('~~~TypeScript\n' + src + '\n~~~')
  const runs = codeRuns(block.text, block.language)
  assert.equal(runs.map(r => r.text).join(''), src)
  assert.deepEqual(runs.filter(r => r.style).map(r => r.style),
    ['keyword', 'number', 'string', 'comment', 'keyword', 'literal'])
  assert.deepEqual(codeRuns(src, 'text'), [{ text: src, style: '' }])
  assert.equal(codeRuns(src.repeat(400), 'ts').length, 1)
  assert.equal(codeRuns('print("#") # ok', 'python').at(-1).style, 'comment')
})

test('table copy keeps the original Markdown and exports plain rectangular TSV', () => {
  const src = '| ID | code |\n| --: | :--: |\n| **1** | `a\\|b` |\n| 2 |'
  const [block] = markdown(src + '\n\nmore')
  assert.equal(block.text, src)
  assert.equal(tableTsv(block.rows), 'ID\tcode\n1\ta|b\n2\t')
})


test('a stable connection redials immediately and repeated drops back off to eight seconds', () => {
  let wait = reconnectDelay(5000, 8000)
  assert.equal(wait, 0)
  for (const expected of [1000, 2000, 4000, 8000, 8000]) {
    wait = reconnectDelay(0, wait)
    assert.equal(wait, expected)
  }
  assert.equal(reconnectDelay(4999, 1000), 2000)
})

test('message order preserves text on both sides of adjacent tools and unnamed files', () => {
  const parts = [{type:'text', text:'before'}, {type:'tool-Read'}, {type:'step-start'},
    {type:'dynamic-tool', toolName:'Skill'}, {type:'text', text:'after'}, {type:'file', mediaType:'image/png'}]
  const groups = messageGroups(parts)
  assert.deepEqual(groups.map(g => g.kind), ['text','tool','text','file'])
  assert.deepEqual(groups[1].parts, [parts[1], parts[3]])
  assert.deepEqual(messageGroups([{type:'text', text:''}, {type:'reasoning', text:'hidden'}]), [])
})

test('tool rows read nested ACP arguments, and detail shows document content without model markers', () => {
  const p = {type:'dynamic-tool', toolName:'Read', state:'output-available',
    input:{args:{file_path:'/one/two/three/four.md', offset:0}},
    output:{markdown:'before\n...[alma compacted 10 chars — internal]...\nafter', other:true}}
  assert.deepEqual(toolLabel(p), {title:'读取',subject:'two/three/four.md',status:'完成'})
  assert.deepEqual(toolSections(p), [
    {title:'输入',text:'/one/two/three/four.md'}, {title:'参数',text:'offset: 0'},
    {title:'输出',text:'before\n…\nafter'}])
  assert.equal(toolLabel({...p,state:'approval-requested'}).status, '等待批准')
  assert.equal(toolLabel({...p,state:'output-denied'}).status, '已拒绝')
  assert.equal(toolSections({...p,output:false}).at(-1).text, 'false')
})

test('tool input and both output streams update once and final shell result replaces the tail', () => {
  let rows = [{id:'m',message:{role:'assistant',parts:[{type:'tool-Bash',toolCallId:'c'}]}}]
  const seen = new Map()
  const send = (...deltas) => {
    const old = rows[0]
    rows = applyEvent(rows, {type:'message_delta', data:{messageId:'m', deltas:deltas.map(d => ({toolCallId:'c',...d}))}}, seen)
    assert.notEqual(rows[0], old)
    return rows[0].message.parts[0]
  }
  const stream = {type:'tool_output_streaming', seq:3, stream:{stdout:'a'.repeat(100005), stderr:'warn'}}
  let part = send({type:'tool_input_append',seq:1,inputKey:'command',text:'pwd'},
    {type:'tool_input_append',seq:2,inputKey:'command',text:' -P'}, stream, stream,
    {type:'tool_output_streaming',seq:4,stream:{stdout:'b'}})
  assert.equal(part.streamingOutput.stdout.length, 100000)
  assert.equal(part.streamingOutput.stdout.at(-1), 'b')
  assert.equal(toolSections(part).at(-1).text, 'warn')
  assert.equal(toolLabel(part).status, '运行中')
  part = send({type:'tool_output_set',seq:5,state:'output-available',input:{description:'check'},
    output:{stdout:'done',stderr:'oops',exitCode:2}})
  assert.equal(part.input.command, 'pwd -P')
  assert.equal(toolLabel(part).status, '退出码 2')
  assert.deepEqual(toolSections(part).slice(-2), [{title:'输出',text:'done'}, {title:'错误',text:'oops'}])
  part = send({type:'part_update',seq:6,updates:{state:'output-error',errorText:'failed'}})
  assert.equal(toolSections(part)[0].text, 'failed')
  assert.equal(toolLabel(part).status, '失败')
})

test('attachment thumbnails only load inline raster sources and show decoded file sizes', () => {
  const file = {type:'file', filename:'report.Pdf', url:'data:application/pdf;base64,QQ=='}
  assert.equal(attachmentDetail(file, true), '1 B')
  assert.equal(attachmentDetail(file, false), 'PDF')
  assert.equal(attachmentDetail({...file,url:'data:text/plain;base64,'+'A'.repeat(1600)}, true), '1 KB')
  assert.equal(inlineImage({url:'data:image/png;base64,YQ=='}), true)
  for (const url of ['file:///private/picture.png','https://example.org/i.jpg','data:image/svg+xml;base64,YQ==']) {
    assert.equal(inlineImage({url,mediaType:'image/png'}), false)
  }
})

test('model picker groups current, ordered favorites and providers, distinguishing duplicate names', () => {
  const models = [
    { providerId:'z', providerName:'Zeta', id:'m1', name:'Beta · Source' },
    { providerId:'z', providerName:'Zeta', id:'m2', name:'Beta · Source' },
    { providerId:'a', providerName:'Alpha', id:'group/fast', name:' · routing group' }
  ]
  const favs = ['z:m2', 'unknown', 'z:m1']
  const groups = modelGroups(models, favs, 'z:m1', '')
  assert.deepEqual(groups.map(g => g.title), ['当前','收藏','Alpha','Zeta'])
  assert.deepEqual(groups[1].rows.map(r => r.detail), ['Source · m2', 'Source · m1'])
  assert.equal(groups.flatMap(g => g.rows).filter(r => r.active).length, 1)
  assert.equal(modelName(models[2]), 'fast · routing group')
  assert.equal(modelGroups(models, favs, 'z:m1', ' M1 ')[0].rows[0].active, true)
  assert.deepEqual(modelGroups(models, favs, '', 'ALPHA').map(g => g.title), ['Alpha'])
  assert.equal(modelGroups(models, favs, '', 'none').length, 0)
})

test('reasoning and speed use offered levels and only travel with supported models', () => {
  const m = {providerId:'p',id:'m',providerType:'acp',capabilities:{
    reasoning:true,reasoningLevels:['minimal','high','max'],acpFastMode:true,acpUltrafast:true}}
  assert.deepEqual(levels({}), ['low','medium','high'])
  assert.deepEqual(modelChange(m,'medium'), {model:'p:m',reasoningEffort:'high',skipUpdatedAt:true})
  assert.deepEqual(modelChange(m,'max'), {model:'p:m',skipUpdatedAt:true})
  assert.deepEqual(speeds(m), ['标准','Fast','Ultrafast'])
  assert.deepEqual(speeds({capabilities:{serviceTiers:['priority']}}), ['标准','Fast'])
  assert.deepEqual(speedChange('Ultrafast'), {fastMode:true,skipUpdatedAt:true,metadata:{ultrafast:true}})
  assert.deepEqual(speedChange('标准'), {fastMode:false,skipUpdatedAt:true})
  const t = {id:'one',model:'p:m',reasoningEffort:'high',fastMode:false}
  const request = model => JSON.parse(generate(t,'hello','UTC',[],model)).data
  assert.equal(request(m).reasoningEffort, 'high')
  assert.equal(request(m).fastMode, false)
  assert.equal('reasoningEffort' in request({}), false)
  assert.equal('fastMode' in request({}), false)
})

test('phone preferences retain supported options and recover invalid fields independently', () => {
  const defaults = { appearance: 'dark', launch: '对话', textSize: 17, terminal: 13 }
  for (const raw of ['', 'null', '{', '{"appearance":"bad","launch":"x","textSize":1,"terminal":25}']) {
    assert.deepEqual(phonePrefs(raw), defaults)
  }
  const saved = { appearance: 'system', launch: '个人助手', textSize: 21, terminal: 8 }
  assert.deepEqual(phonePrefs(JSON.stringify(saved)), saved)
  assert.deepEqual(phonePrefs('{"launch":"Agent","terminal":9.5}'), { ...defaults, launch: 'Agent' })
})

test('device display omits link path, code, userinfo, port and query parameters', () => {
  const target = 'https://example.org:4567/c/example?x=1'
  assert.deepEqual(connectionInfo({ target, code: 'sample' }, ' Desk '), {
    host: 'example.org', name: 'Desk', status: '已连接 · 经中继', encryption: '端到端', pairedAt: undefined
  })
  assert.equal(connectionInfo({ target: 'https://user:example@example.org', code: '' }).host, '')
  assert.equal(connectionInfo({ target, code: '' }).encryption, '仅传输层')
  assert.equal(connectionInfo({ target: 'http://[::1]:80', code: '' }).encryption, '未加密')
})

test('desktop changes only write the chosen field and support resetting the tool model', () => {
  const before = desktopPrefs({ chat: { defaultModel: 'keep', autoCollapseReasoning: true },
    ui: { toolCardDefaultExpand: 'never' }, toolModel: { model: 'p:m' } })
  assert.deepEqual(before, { tools: 'never', fold: true, toolModel: 'p:m' })
  assert.equal(settingsPatch(before, before), '{}')
  const patch = change => JSON.parse(settingsPatch(before, { ...before, ...change }))
  assert.deepEqual(patch({ tools: 'auto' }), { ui: { toolCardDefaultExpand: 'auto' } })
  assert.deepEqual(patch({ fold: false }), { chat: { autoCollapseReasoning: false } })
  assert.deepEqual(patch({ toolModel: '' }), { toolModel: { model: '' } })
})

test('tool expansion follows the desktop default until explicitly opened or closed', () => {
  const prefs = desktopPrefs({})
  assert.equal(expandTools(prefs, true), true)
  assert.equal(expandTools(prefs, false), false)
  assert.equal(expandTools({ ...prefs, fold: true }, true), false)
  assert.equal(expandTools({ ...prefs, tools: 'always' }, false), true)
  assert.equal(expandTools({ ...prefs, tools: 'never' }, true), false)
  assert.equal(expandTools({ ...prefs, tools: 'never' }, true, true), true)
  assert.equal(expandTools({ ...prefs, tools: 'always' }, true, false), false)
})

test('ordered text, independent shell output, snapshot watermark and stale epochs', () => {
  const seen = new Map()
  let rows = [{id:'a', metadata:{streamEpoch:'current',streamSeq:1}, message:{parts:[
    {type:'text',text:'A'}, {type:'tool-Bash',toolCallId:'t'}
  ]}}]
  const push = (...deltas) => {
    rows = applyEvent(rows,{type:'message_delta',data:{messageId:'a',deltas}},seen)
    return rows
  }
  const word = (seq,text) => ({type:'text_append',partIndex:0,seq,text,streamEpoch:'current'})
  const shell = seq => ({type:'tool_output_streaming',partIndex:-1,toolCallId:'t',seq,stream:{stdout:String(seq)}})
  const initial = rows
  assert.equal(push(word(1,'A'),word(3,'C')), initial)
  push(shell(1), shell(1), shell(2), shell(3),word(2,'B'))
  assert.equal(rows[0].message.parts[0].text,'ABC')
  assert.equal(rows[0].message.parts[1].streamingOutput.stdout,'123')
  const finished = rows
  assert.equal(push({...word(4,'X'),streamEpoch:'previous'}, word(3,'C')),finished)
  assert.equal(seen.get('a').pending.size,0)
})

test('list delta uses the unfiltered server order and rejects mismatched bases', () => {
  const held = [{id:'a',metadata:{gtdStatus:'archived'}},{id:'b'},{id:'c'}]
  const delta = {base:'one',count:3,gone:[1],rows:[[0,{id:'x',isFavorited:true}]]}
  const next = threadList(JSON.stringify(delta),held,'one')
  assert.equal(next[2],held[2])
  assert.deepEqual(groupChats(next,'',''),[[next[0]],[],[held[2]]])
  assert.equal(threadList(JSON.stringify(delta),held,'two'),undefined)
  assert.equal(threadList(JSON.stringify({...delta,count:2}),held,'one'),undefined)
  assert.deepEqual(groupChats([{id:'y',title:'ABC',workspaceId:'p',isGenerating:true},...next],'p',' ab ')[1].map(t=>t.id),['y'])
})

test('completion keeps the earlier window and detects changed paths', () => {
  const rows = Array.from({length:240},(_,i)=>({id:String(i)}))
  const messages = rows.slice(200).map(m=>({...m,done:true}))
  const merged = mergeTail(rows,{messagesOffset:210,messages},10)
  assert.equal(merged[199],rows[199])
  assert.equal(merged[200],messages[0])
  assert.equal(mergeTail(rows,{messagesOffset:209,messages},10),undefined)
})

test('incremental markdown equals full parsing at every split and after replacement', () => {
  const tail = new MarkdownTail()
  for (const text of ['# 标题\n\n段落\n换行\n\n~~~ts\na\n\nb\n~~~\n\n| 表 |\n| - |\n| 值 |\n\n- 结尾',
    '重写\n\n**粗体**\n\n末尾','CRLF\r\n\r\n正文']) {
    for (let i=0;i<=text.length;i++) assert.deepEqual(tail.parse(text.slice(0,i)),markdown(text.slice(0,i)))
  }
  const first = tail.parse('已完成\n\n输入')[0]
  assert.equal(tail.parse('已完成\n\n输入中')[0],first)
})

test('file-only replies deduplicate end resources and preserve literal path characters', () => {
  const file = { type: 'file', path: '/tmp/报告 #1%.pdf' }
  const files = replyFiles({ metadata: { endResources: [file, file, { type: 'website' }, { type: 'file', path: '../x' }] } })
  assert.equal(files.length, 1)
  assert.equal(files[0].filename, '报告 #1%.pdf')
  assert.equal(downloadRoute(files[0].url), '/api/files-abs-binary?path=' + encodeURIComponent(file.path))
  assert.equal(messageGroups(files)[0].kind, 'file')
})

test('downloads accept desktop files and known media routes only', () => {
  assert.equal(downloadRoute('file:///tmp/a%20b.pdf'), '/api/files-abs-binary?path=%2Ftmp%2Fa%20b.pdf')
  assert.equal(downloadRoute('http://localhost:23001/api/gallery/cache/a.png'), '/api/gallery/cache/a.png')
  for (const path of ['https://example.org/a', '//other/dir', '/api/threads', '/api/gallery/cache/../threads',
    'http://localhost.example.org/api/gallery/cache/a.png', '/api/files-abs-binary?path=x&key=y']) {
    assert.equal(downloadRoute(path), '')
  }
})

test('startup preview is bounded, pairing-specific and contains no messages or metadata', () => {
  const rows = Array.from({ length: 20 }, (_, i) => ({
    id: String(i), title: '对话 ' + i, metadata: { gtdStatus: i === 0 ? 'archived' : 'active', extra: 'private' },
    messages: [{ text: 'private' }], isFavorited: i === 1, isGenerating: i === 2
  }))
  const raw = chatPreview('one', rows)
  assert.doesNotMatch(raw, /private|messages|metadata/)
  const preview = previewRows('one', raw)
  assert.equal(preview.length, 16)
  assert.equal(preview[0].id, '1')
  assert.deepEqual(groupChats(preview, '', '').map(group => group.length), [1, 1, 14])
  assert.deepEqual(previewRows('two', raw), [])
  assert.deepEqual(previewRows('', raw), [])
  assert.deepEqual(previewRows('one', '{'), [])
  assert.deepEqual(previewRows('one', '{"pairing":"one","rows":[null]}'), [])
})

test('lazy list keeps keys stable except for changes to displayed thread fields', () => {
  const row = { id: 'id', title: 'A:B', workspaceId: 'C' }
  const key = chatRowKey(row)
  assert.equal(chatRowKey({ ...row, messages: [{}] }), key)
  for (const change of [{ id: 'b' }, { title: 'A', workspaceId: 'B:C' }, { workspaceId: 'D' },
    { updatedAt: 'now' }, { isGenerating: true }, { model: 'model' }]) {
    assert.notEqual(chatRowKey({ ...row, ...change }), key)
  }
  assert.equal(chatRowKey({ id: '', title: '收藏' }), 'group:收藏')
})
