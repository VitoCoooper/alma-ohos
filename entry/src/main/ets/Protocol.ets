export interface PairingOffer {
  target: string
  code: string
  pairedAt?: string
  assetRevision?: string
}

export function reconnectDelay(connectedMs: number, previous: number): number {
  return connectedMs >= 5000 ? 0 : Math.min(8000, Math.max(1000, previous * 2))
}

export function parseLink(raw: string): PairingOffer {
  const link = raw.trim()
  if (!/^alma:\/{0,2}connect\?/i.test(link)) throw Error('link')
  const args = new Map<string, string>()
  for (const item of link.slice(link.indexOf('?') + 1).split('&')) {
    const pos = item.indexOf('=')
    if (pos > 0) args.set(decodeURIComponent(item.slice(0, pos)), decodeURIComponent(item.slice(pos + 1)))
  }
  const target = (args.get('u') ?? '').replace(/\/+$/, '')
  const code = args.get('k') ?? ''
  if (!/^https?:\/\/[^/?#@\s\\]+(\/[^?#\s\\]*)?$/i.test(target)) throw Error('target')
  if ((args.get('e2e') === '1') !== (code.length > 0)) throw Error('code')
  return { target, code }
}

export interface Thread {
  id: string
  title: string
  model?: string
  reasoningEffort?: string
  fastMode?: boolean
  workspaceId?: string
  isGenerating?: boolean
  updatedAt?: string
  isFavorited?: boolean
  metadata?: Metadata
  messages?: Message[]
  messagesOffset?: number
}

export interface Part {
  type: string
  text?: string
  filename?: string
  mediaType?: string
  url?: string
  toolCallId?: string
  toolName?: string
  rawInput?: Object
  errorText?: string
  streamingOutput?: ShellOutput
  input?: Object
  output?: Object
  state?: string
}

export interface Metadata {
  ultrafast?: boolean
  gtdStatus?: string
}

export interface Message {
  id: string
  createdAt?: string
  metadata?: Watermark
  message: Body
}

export interface Body {
  role: string
  parts: Part[]
}

interface EndResource { type: string; path?: string }
interface Watermark { endResources?: EndResource[]; streamEpoch?: string; streamSeq?: number }

export interface Delta {
  streamEpoch?: string
  type: string
  seq: number
  partIndex: number
  text?: string
  part?: Part
  toolCallId?: string
  inputKey?: string
  input?: Fields
  stream?: ShellOutput
  errorText?: string
  updates?: Part
  output?: Object
  state?: string
}

export interface WorkspaceChange {
  id: string
  workspaceId?: string | null
}

export function moveThread(rows: Thread[], change: WorkspaceChange): void {
  const row = rows.find((t: Thread) => t.id === change.id)
  if (row) row.workspaceId = change.workspaceId ?? undefined
}

export interface EventData extends Message, WorkspaceChange {
  threadId: string
  messageId: string
  deltas: Delta[]
}

export interface ThreadEvent {
  type: string
  data: EventData
}

export function messageText(m: Message): string {
  return (m.message?.parts ?? []).map((p: Part) => p.type === 'text' ? p.text : p.filename)
    .filter((s?: string) => !!s).join('\n')
}

export function inlineImage(p: Part): boolean {
  return /^data:image\/(png|jpe?g|webp|gif|heic|heif);base64,/i.test(p.url ?? '')
}

export function attachmentDetail(p: Part, pending: boolean): string {
  const url = p.url ?? ''
  if (pending && url.startsWith('data:') && url.includes(';base64,')) {
    const length = url.length - url.indexOf(',') - 1
    const bytes = Math.floor(length * 3 / 4) - (url.endsWith('==') ? 2 : url.endsWith('=') ? 1 : 0)
    if (bytes < 1000) return bytes + ' B'
    return bytes < 1000000 ? Math.round(bytes / 1000) + ' KB' : (bytes / 1000000).toFixed(1) + ' MB'
  }
  const name = p.filename ?? ''
  const ext = name.lastIndexOf('.') > 0 ? name.slice(name.lastIndexOf('.') + 1) : ''
  return (ext || p.mediaType?.split('/').pop() || '文件').toUpperCase()
}

export interface MessageGroup {
  kind: string
  parts: Part[]
}

export function messageGroups(parts: Part[]): MessageGroup[] {
  const groups: MessageGroup[] = []
  for (const p of parts) {
    const kind = p.type === 'dynamic-tool' || p.type.startsWith('tool-') ? 'tool' : p.type
    if (kind !== 'tool' && kind !== 'file' && !(kind === 'text' && p.text)) continue
    const last = groups[groups.length - 1]
    if (last?.kind === kind && kind !== 'file') last.parts.push(p)
    else groups.push({ kind, parts: [p] })
  }
  return groups
}

interface ShellOutput { stdout?: string; stderr?: string; exitCode?: number; timedOut?: boolean; running?: boolean; signal?: string; durationMs?: number }
type Fields = Record<string, Object>

function fields(value?: Object): Fields {
  return value && typeof value === 'object' && !Array.isArray(value) ? value as Fields : {}
}

function field(obj: Fields, key: string): string {
  const v = obj[key]
  return typeof v === 'string' ? v : ''
}

function argumentsOf(p: Part): Fields {
  const input = fields(p.input ?? p.rawInput)
  return typeof input['args'] === 'object' && input['args'] !== null ? fields(input['args']) : input
}

const verbs: Record<string, string> = {
  'Read': '读取', 'Edit': '已编辑', 'MultiEdit': '已编辑', 'NotebookEdit': '已编辑', 'Write': '已写入',
  'Glob': '匹配', 'Grep': '搜索', 'WebSearch': '搜索网页', 'WebFetch': '抓取', 'Bash': '已运行',
  'run_script': '已运行', 'Task': '委派', 'Agent': '委派', 'Skill': '使用技能', 'TodoWrite': '更新'
}

export interface ToolLabel { title: string; subject: string; status: string }

export function toolLabel(p: Part): ToolLabel {
  const name = p.toolName || p.type.slice(5) || '工具'
  const args = argumentsOf(p)
  let subject = ''
  if (['Read', 'Write', 'Edit', 'MultiEdit', 'NotebookEdit'].includes(name)) {
    const path = field(args, 'file_path') || field(args, 'path') || field(args, 'notebook_path')
    subject = path.split('/').filter((s: string) => !!s).slice(-3).join('/')
  } else if (name === 'Bash' || name === 'run_script') {
    subject = field(args, 'description') || field(args, 'command').slice(0, 80)
  } else if (name === 'Task' || name === 'Agent') subject = field(args, 'description') || field(args, 'prompt')
  else if (name === 'Skill') subject = field(args, 'skill') || field(args, 'name')
  else if (name === 'TodoWrite') subject = '待办事项'
  else if (name === 'Grep' || name === 'Glob') subject = field(args, 'pattern')
  else if (name === 'WebSearch') subject = field(args, 'query')
  else if (name === 'WebFetch') subject = field(args, 'url')
  else {
    for (const k of Object.keys(args).sort()) {
      const s = field(args, k)
      if (s && s.length < 200) { subject = s; break }
    }
  }
  const shell = fields(p.output) as ShellOutput
  let status = '运行中'
  if (p.state === 'approval-requested') status = '等待批准'
  else if (p.state === 'output-denied') status = '已拒绝'
  else if (p.state === 'output-error') status = '失败'
  else if (p.state === 'output-available' && !shell.running) {
    status = shell.timedOut ? '已超时' : shell.exitCode ? '退出码 ' + shell.exitCode :
      shell.signal ? '已终止 ' + shell.signal : '完成'
  }
  const title = verbs[name] || (/\s/.test(name) ? name.slice(0, 300) : name.replace(/[_-]+/g, ' '))
  if (status === '运行中' || status === '等待批准') {
    if (name === 'Bash' || name === 'run_script') return { title: status === '运行中' ? status : '运行', subject, status }
    return { title: title.replace(/^已/, ''), subject, status }
  }
  return { title, subject, status }
}

export interface ToolSection { title: string; text: string }

function plain(value?: Object): string {
  if (value === undefined || value === null) return ''
  return typeof value === 'string' ? value : JSON.stringify(value, null, 2)
}

function cleanOutput(text: string): string {
  return text.replace(/\n?\.{3}\[alma compacted\b[^\n]*?\]\.{3}\n?/g, '\n…\n')
    .replace(/\.{0,3}\[alma compacted\b[^\]\n]*\]\.{0,3}/g, '…')
    .replace(/\n*\[TRUNCATED for storage:[^\n]*\]/g, '\n…')
}

export function toolSections(p: Part): ToolSection[] {
  const sections: ToolSection[] = []
  const args = argumentsOf(p)
  const primary = ['command', 'code', 'content', 'new_string', 'query', 'pattern', 'prompt', 'url', 'file_path', 'path']
    .find((k: string) => !!field(args, k))
  if (p.errorText) sections.push({ title: '错误', text: p.errorText })
  if (primary) sections.push({ title: '输入', text: field(args, primary) })
  const rest = Object.keys(args).sort().filter((k: string) => k !== primary && args[k] != null)
    .map((k: string) => k + ': ' + plain(args[k])).join('\n')
  const input = p.input ?? p.rawInput
  if (rest) sections.push({ title: primary ? '参数' : '输入', text: rest })
  else if (typeof input === 'string' || Array.isArray(input)) sections.push({ title: '输入', text: plain(input) })
  const output = fields(p.output ?? p.streamingOutput)
  if (typeof output['stdout'] === 'string' || typeof output['stderr'] === 'string') {
    sections.push({ title: '输出', text: cleanOutput(field(output, 'stdout')) })
    sections.push({ title: '错误', text: cleanOutput(field(output, 'stderr')) })
  } else {
    const key = ['markdown', 'content', 'text', 'output', 'result'].find((k: string) => !!field(output, k))
    sections.push({ title: '输出', text: cleanOutput(key ? field(output, key) : plain(p.output)) })
  }
  return sections.filter((s: ToolSection) => !!s.text)
}

interface SendMetadata { sentAtTimeZone: string }

interface RequestData {
  threadId: string
  model?: string
  reasoningEffort?: string
  fastMode?: boolean
  tools: string[]
  enabledMCPServerIds: string[]
  userMessage: Body
  userMessageMetadata: SendMetadata
  retryOfMessageId: string | null
  replaceMessageId: string | null
  fromQuickChat: boolean
}

interface Generation {
  type: string
  data: RequestData
}

export function generate(thread: Thread, text: string, zone: string, files: Part[] = [], model?: Model): string {
  const request: Generation = {
    type: 'generate_response',
    data: {
      threadId: thread.id, model: thread.model, tools: ['__auto__'], enabledMCPServerIds: [],
      userMessage: { role: 'user', parts: files.concat([{ type: 'text', text }]) },
      userMessageMetadata: { sentAtTimeZone: zone }, retryOfMessageId: null,
      replaceMessageId: null, fromQuickChat: false
    }
  }
  if (model?.capabilities?.reasoning) request.data.reasoningEffort = thread.reasoningEffort
  if (speeds(model).length) request.data.fastMode = thread.fastMode
  return JSON.stringify(request)
}

export class StreamState {
  seq: number = -1
  epoch: string = ''
  shell: number = -1
  pending: Map<number, Delta> = new Map()
}

export function applyEvent(rows: Message[], event: ThreadEvent, seen: Map<string, StreamState>): Message[] {
  const d = event.data
  if (event.type === 'message_delta') {
    const last = rows.length - 1
    const index = rows[last]?.id === d.messageId ? last : rows.findIndex((m: Message) => m.id === d.messageId)
    const row = rows[index]
    if (!row?.message?.parts) return rows
    const parts = row.message.parts
    let state = seen.get(row.id)
    if (!state) {
      state = new StreamState()
      state.seq = row.metadata?.streamSeq ?? -1
      state.epoch = row.metadata?.streamEpoch ?? ''
      seen.set(row.id, state)
    }
    const ready: Delta[] = []
    for (const delta of d.deltas ?? []) {
      if (delta.streamEpoch && state.epoch && delta.streamEpoch !== state.epoch) continue
      if (delta.streamEpoch) state.epoch = delta.streamEpoch
      // Bash 输出和审批更新使用独立序号。
      if ((delta.type === 'tool_output_streaming' && delta.partIndex !== undefined) ||
        (delta.type === 'part_update' && delta.partIndex === -1 && delta.toolCallId)) {
        if (delta.seq > state.shell) {
          state.shell = delta.seq
          ready.push(delta)
        }
        continue
      }
      if (delta.seq <= state.seq) continue
      if (state.seq >= 0 && delta.seq > state.seq + 1) {
        if (state.pending.size < 20) state.pending.set(delta.seq, delta)
        continue
      }
      ready.push(delta)
      state.seq = delta.seq
      while (state.pending.has(state.seq + 1)) {
        state.seq++
        ready.push(state.pending.get(state.seq)!)
        state.pending.delete(state.seq)
      }
    }
    if (!ready.length) return rows
    for (const change of ready) {
      if (change.type === 'part_add' && change.part && !parts[change.partIndex] &&
        (!change.part.toolCallId || !parts.some((p: Part) => p.toolCallId === change.part?.toolCallId))) {
        parts.push(change.part)
      }
      if (['part_update', 'tool_output_set', 'tool_input_append', 'tool_output_streaming'].includes(change.type)) {
        const target = parts[change.partIndex] ?? parts.find((p: Part) => !!change.toolCallId && p.toolCallId === change.toolCallId)
        if (!target) continue
        if (change.stream && change.type === 'tool_output_streaming') {
          const prev = target.streamingOutput
          target.streamingOutput = {
            stdout: ((prev?.stdout ?? '') + (change.stream.stdout ?? '')).slice(-100000),
            stderr: ((prev?.stderr ?? '') + (change.stream.stderr ?? '')).slice(-100000)
          }
        }
        if (change.type === 'tool_input_append' && change.inputKey && change.inputKey !== '__proto__') {
          const input = fields(target.input)
          input[change.inputKey] = field(input, change.inputKey) + (change.text ?? '')
          target.input = input
        }
        if (change.input) {
          const input = fields(target.input)
          for (const key of Object.keys(change.input)) {
            if (key !== '__proto__') input[key] = change.input[key]
          }
          target.input = input
        }
        target.errorText = change.updates?.errorText ?? change.errorText ?? target.errorText
        target.input = change.updates?.input ?? target.input
        target.output = change.updates?.output ?? change.output ?? target.output
        target.state = change.updates?.state ?? change.state ?? target.state
        target.text = change.updates?.text ?? target.text
      }
      if (change.type === 'text_append' && parts[change.partIndex]?.type === 'text') {
        const part = parts[change.partIndex]
        part.text = (part.text ?? '') + (change.text ?? '')
      }
    }
    const result = rows.slice()
    result[index] = { id: row.id, createdAt: row.createdAt, metadata: row.metadata, message: row.message }
    return result
  }
  if (['message_added', 'message_updated', 'message_sync', 'message_streaming'].includes(event.type) &&
    d.id && d.message?.parts) {
    const index = rows.findIndex((m: Message) => m.id === d.id)
    if (index < 0) return rows.concat([d])
    if (event.type === 'message_updated' && seen.has(d.id)) return rows
    const state = seen.get(d.id)
    if (state && d.metadata?.streamSeq !== undefined && d.metadata.streamEpoch === state.epoch &&
      d.metadata.streamSeq < state.seq) return rows
    if (event.type === 'message_sync' || d.metadata?.streamSeq !== undefined) seen.delete(d.id)
    rows[index] = d
    return rows.slice()
  }
  return rows
}

export function prepend(older: Message[], rows: Message[]): Message[] {
  const existing = new Set(rows.map((row: Message) => row.id))
  return older.filter((row: Message) => !existing.has(row.id)).concat(rows)
}

export function mergeTail(rows: Message[], page: Thread, offset: number): Message[] | undefined {
  const tail = page.messages ?? []
  const start = (page.messagesOffset ?? 0) - offset
  if (start <= 0) return tail
  if (!tail.length || rows[start]?.id !== tail[0].id) return undefined
  return rows.slice(0, start).concat(tail)
}

export function groupChats(rows: Thread[], project: string, search: string): Thread[][] {
  const groups: Thread[][] = [[], [], []]
  const q = search.trim().toLowerCase()
  for (const t of rows) {
    if (t.metadata?.gtdStatus === 'archived' || (project && t.workspaceId !== project)) continue
    if (q && !(t.title || '新对话').toLowerCase().includes(q)) continue
    groups[t.isFavorited ? 0 : t.isGenerating ? 1 : 2].push(t)
  }
  return groups
}

interface ChatPreview {
  pairing: string
  rows: Thread[]
}

export function chatPreview(pairing: string, rows: Thread[]): string {
  const preview: ChatPreview = { pairing, rows: [] }
  for (const t of rows) {
    if (t.metadata?.gtdStatus === 'archived') continue
    preview.rows.push({ id: t.id, title: t.title || '新对话', updatedAt: t.updatedAt, isFavorited: t.isFavorited,
      isGenerating: t.isGenerating, workspaceId: t.workspaceId, model: t.model })
    if (preview.rows.length === 16) break
  }
  return JSON.stringify(preview)
}

export function previewRows(pairing: string, raw: string): Thread[] {
  if (!pairing || !raw) return []
  try {
    const preview = JSON.parse(raw) as ChatPreview
    if (preview.pairing === pairing && Array.isArray(preview.rows) &&
      preview.rows.every((t: Thread) => typeof t.id === 'string' && !!t.id && typeof t.title === 'string')) {
      return preview.rows
    }
  } catch {
    return []
  }
  return []
}

export function chatRowKey(t: Thread): string {
  return t.id ? [t.id, t.title, t.workspaceId, t.updatedAt, t.isGenerating ? '1' : '0', t.model].join('\u0000') :
    'group:' + t.title
}

interface ListDelta {
  base: string
  count: number
  gone: number[]
  rows: (number | Thread)[][]
}

export function threadList(raw: string, held: Thread[], tag: string): Thread[] | undefined {
  const parsed = JSON.parse(raw) as Thread[] | ListDelta
  if (Array.isArray(parsed)) return parsed.every((t: Thread) => !!t.id) ? parsed : undefined
  const delta = parsed as ListDelta
  if (!tag || delta.base !== tag || !Array.isArray(delta.rows) || !Array.isArray(delta.gone)) return undefined
  const next: Thread[] = []
  let added = 0
  let gone = 0
  for (let i = 0; i <= held.length; i++) {
    while (delta.rows[added]?.[0] === next.length) {
      const row = delta.rows[added++][1] as Thread
      if (!row?.id) return undefined
      next.push(row)
    }
    if (i === held.length) break
    if (delta.gone[gone] === i) gone++
    else next.push(held[i])
  }
  return added === delta.rows.length && gone === delta.gone.length && next.length === delta.count ? next : undefined
}

export interface Pane {
  pane_id: string
  workspace_id: string
  tab_id: string
  agent?: string
  agent_status: string
  label?: string
  turn_title?: string
  terminal_title_stripped?: string
  blocked_kind?: string
  parent_pane_id?: string
}

export interface AgentSpace { workspace_id: string; label: string }
interface AgentTab { tab_id: string; label: string }
export interface Snapshot { workspaces: AgentSpace[]; tabs: AgentTab[]; panes: Pane[] }
export interface FleetEvent { type: string; online?: boolean; snapshot?: Snapshot }

export function paneTitle(p: Pane, snapshot: Snapshot): string {
  return snapshot.tabs?.find((t: AgentTab) => t.tab_id === p.tab_id)?.label || p.label ||
    p.terminal_title_stripped || p.turn_title || p.agent || p.pane_id
}

export function groupOf(status?: string): string {
  if (status === 'blocked') return '需要你'
  if (status === 'working') return '工作中'
  return '已处理'
}

interface Call { name: string; input?: Object; result?: string; done?: boolean }
export interface AgentItem { id: string; kind: string; text?: string; tool?: Call; time?: string }
export interface AgentPage { items: AgentItem[]; start: number; end: number; type?: string }
export interface AgentResponse { page?: AgentPage; error?: Object }

export function agentMessages(items: AgentItem[]): Message[] {
  return items.filter((i: AgentItem) => i.kind !== 'thinking').map((i: AgentItem): Message => {
    const part: Part = i.tool ? { type: 'dynamic-tool', toolName: i.tool.name, input: i.tool.input,
      output: i.tool.result, state: i.tool.done ? 'output-available' : 'input-available' } :
      { type: 'text', text: i.text }
    return { id: i.id, createdAt: i.time, message: { role: i.kind, parts: [part] } }
  })
}

export function mergeItems(rows: Message[], items: AgentItem[]): Message[] {
  const result = rows.slice()
  for (const row of agentMessages(items)) {
    const index = result.findIndex((m: Message) => m.id === row.id)
    if (index < 0) result.push(row)
    else result[index] = row
  }
  return result
}

export interface Activity {
  id: string
  title: string
  summary: string
  status: string
  at?: string
  threadId?: string
  runThreadId?: string
  herdrPaneId?: string
}
export interface Day { attention: Activity[]; items: Activity[]; quiet: Activity[]; running: number; threadId?: string }
export interface Routine { id: string; name: string; enabled: boolean; schedule: string; lastRunResult?: string }
interface Capabilities {
  vision?: boolean
  reasoning?: boolean
  reasoningLevels?: string[]
  serviceTiers?: string[]
  defaultServiceTier?: string
  acpFastMode?: boolean
  acpUltrafast?: boolean
}
export interface Model {
  id: string
  name: string
  providerName: string
  providerId: string
  providerType?: string
  capabilities?: Capabilities
}
export interface Models { data: Model[] }
interface ChatDefaults { defaultModel?: string; autoCollapseReasoning?: boolean }
interface ToolDefaults { model?: string }
interface UiDefaults { toolCardDefaultExpand?: string }
export interface ModelSettings {
  favoriteModels?: string[]
  chat?: ChatDefaults
  ui?: UiDefaults
  toolModel?: ToolDefaults
}

export interface ConnectionInfo {
  name: string
  host: string
  status: string
  encryption: string
  pairedAt?: string
}

export function connectionInfo(offer: PairingOffer, name?: string): ConnectionInfo {
  const host = offer.target.match(/^https?:\/\/(\[[0-9a-f:]+\]|[a-z0-9.-]+)(?::\d+)?(?:[/?#]|$)/i)?.[1] ?? ''
  return {
    name: name?.trim() || host || '电脑', host,
    status: offer.code ? '已连接 · 经中继' : '已连接 · 直连',
    encryption: offer.code ? '端到端' : /^https:/i.test(offer.target) ? '仅传输层' : '未加密',
    pairedAt: offer.pairedAt
  }
}

export interface PhonePrefs {
  appearance: string
  textSize: number
  launch: string
  terminal: number
}

export function phonePrefs(raw: string): PhonePrefs {
  let p: PhonePrefs | undefined = undefined
  try {
    if (raw) p = JSON.parse(raw) as PhonePrefs
  } catch {
    p = undefined
  }
  return {
    appearance: p?.appearance === 'light' || p?.appearance === 'system' ? p.appearance : 'dark',
    textSize: p && [15, 17, 19, 21].includes(p.textSize) ? p.textSize : 17,
    launch: p?.launch === 'Agent' || p?.launch === '个人助手' ? p.launch : '对话',
    terminal: p && Number.isInteger(p.terminal) && p.terminal >= 8 && p.terminal <= 24 ? p.terminal : 13
  }
}

export interface DesktopPrefs { tools: string; fold: boolean; toolModel: string }

export function desktopPrefs(s: ModelSettings): DesktopPrefs {
  const raw = s.ui?.toolCardDefaultExpand
  return { tools: raw === 'always' || raw === 'never' ? raw : 'auto',
    fold: s.chat?.autoCollapseReasoning === true, toolModel: s.toolModel?.model || '' }
}

export function settingsPatch(before: DesktopPrefs, after: DesktopPrefs): string {
  const patch: ModelSettings = {}
  if (before.tools !== after.tools) patch.ui = { toolCardDefaultExpand: after.tools }
  else if (before.fold !== after.fold) patch.chat = { autoCollapseReasoning: after.fold }
  else if (before.toolModel !== after.toolModel) patch.toolModel = { model: after.toolModel }
  return JSON.stringify(patch)
}

export function expandTools(prefs: DesktopPrefs, live: boolean, opened?: boolean): boolean {
  if (opened !== undefined) return opened
  return prefs.tools === 'always' || (prefs.tools === 'auto' && live && !prefs.fold)
}


export interface ModelRow { model: Model; title: string; detail: string; active: boolean }
export interface ModelGroup { title: string; rows: ModelRow[]; current: boolean }

export function modelKey(m: Model): string {
  return m.providerId + ':' + m.id
}

export function modelName(m: Model): string {
  const name = m.name?.trim() || m.id
  if (!name.startsWith('·')) return name
  const source = name.slice(1).trim()
  const base = source.toLowerCase() === 'routing group' ? m.id.split('/').pop() || m.id : m.id
  return source ? base + ' · ' + source : base
}

export function modelGroups(models: Model[], favorites: string[], current: string, query: string): ModelGroup[] {
  const q = query.trim().toLowerCase()
  const providers = new Map<string, Model[]>()
  const matches = new Map<string, Model>()
  const names = new Set<string>()
  const shared = new Set<string>()
  for (const m of models) {
    const key = m.providerId + ':' + modelName(m)
    if (names.has(key)) shared.add(key)
    names.add(key)
    const provider = m.providerName || m.providerId
    if (q && ![modelName(m), m.id, provider].some((v: string) => v.toLowerCase().includes(q))) continue
    if (matches.has(modelKey(m))) continue
    matches.set(modelKey(m), m)
    if (!providers.has(provider)) providers.set(provider, [])
    providers.get(provider)!.push(m)
  }
  const groups: ModelGroup[] = []
  let highlighted = false
  const add = (title: string, list: Model[], pinned: boolean): void => {
    if (!list.length) return
    const rows = list.map((m: Model): ModelRow => {
      const parts = modelName(m).split(' · ')
      const name = parts.shift() || m.id
      if (shared.has(m.providerId + ':' + modelName(m)) && name !== m.id) parts.push(m.id)
      const active = !highlighted && modelKey(m) === current
      if (active) highlighted = true
      return { model: m, title: name, detail: parts.join(' · '), active }
    })
    groups.push({ title, rows, current: pinned })
  }
  const chosen = matches.get(current)
  if (!q && chosen) add('当前', [chosen], true)
  const starred: Model[] = []
  for (const id of favorites) {
    const m = matches.get(id)
    if (m) starred.push(m)
  }
  add('收藏', starred, false)
  for (const name of Array.from(providers.keys()).sort()) add(name, providers.get(name)!, false)
  return groups
}

export function levels(m: Model): string[] {
  const offered = m.capabilities?.reasoningLevels
  return offered?.length ? offered : ['low', 'medium', 'high']
}

export function speeds(m?: Model): string[] {
  const caps = m?.capabilities
  const acp = m?.providerType === 'acp' && caps?.acpFastMode
  if (!acp && !caps?.serviceTiers?.includes('priority')) return []
  return acp && caps?.acpUltrafast ? ['标准', 'Fast', 'Ultrafast'] : ['标准', 'Fast']
}

export interface ModelChange {
  model?: string
  reasoningEffort?: string
  fastMode?: boolean
  metadata?: Metadata
  skipUpdatedAt: boolean
}

export function modelChange(m: Model, effort: string): ModelChange {
  const patch: ModelChange = { model: modelKey(m), skipUpdatedAt: true }
  const options = levels(m)
  if (m.capabilities?.reasoning && !options.includes(effort)) {
    patch.reasoningEffort = options.includes('medium') ? 'medium' : options[Math.floor(options.length / 2)]
  }
  return patch
}

export function speedChange(speed: string): ModelChange {
  const patch: ModelChange = { fastMode: speed !== '标准', skipUpdatedAt: true }
  if (speed === 'Ultrafast') patch.metadata = { ultrafast: true }
  return patch
}

export function dateKey(date: Date): string {
  return date.getFullYear() + '-' + String(date.getMonth() + 1).padStart(2, '0') + '-' + String(date.getDate()).padStart(2, '0')
}

export function dayPath(span: number, now: Date): string {
  const date = new Date(now.getTime())
  date.setDate(date.getDate() - span)
  return '/api/personal/today?date=' + dateKey(date) + '&days=' + (span === 2 ? 7 : 1) + '&tz=' + (-now.getTimezoneOffset())
}

export function clock(at?: string): string {
  if (!at) return ''
  const time = new Date(at)
  return isNaN(time.getTime()) ? '' : String(time.getHours()).padStart(2, '0') + ':' + String(time.getMinutes()).padStart(2, '0')
}

export interface Block {
  kind: string
  text: string
  level?: number
  marker?: string
  language?: string
  rows?: string[][]
  align?: string[]
}

function cells(line: string): string[] {
  const parts = line.trim().replace(/^\|/, '').split(/(?<!\\)\|/)
  if (parts[parts.length - 1] === '') parts.pop()
  return parts.map((s: string) => s.trim().replace(/\\\|/g, '|'))
}

export function tableColumns(widths: number[], room: number, least: number): number[] {
  let left = room
  let cap = room
  const sorted = widths.slice().sort((a: number, b: number) => a - b)
  for (let i = 0; i < sorted.length; i++) {
    const share = Math.floor(left / (sorted.length - i))
    if (sorted[i] > share) {
      cap = Math.max(least, share)
      break
    }
    left -= sorted[i]
  }
  const fit = widths.map((w: number) => Math.min(w, cap))
  const extra = Math.max(0, room - fit.reduce((a: number, b: number) => a + b, 0))
  return fit.map((w: number, i: number) => w + Math.floor(extra / fit.length) + (i < extra % fit.length ? 1 : 0))
}

export function blockGap(prev: Block | undefined, next: Block): number {
  if (next.marker) return !prev ? 0 : prev.marker ? 4.1 : prev.kind === 'title' ? 4.2 : 3.6
  if (!prev) return next.level === 1 ? 4 : next.level === 2 ? 2 : 0
  if (prev.kind === 'title') {
    if (next.kind === 'title') return 17.7
    return (prev.level ?? 0) >= 3 ? 17.4 : 16
  }
  if (next.kind === 'title') return next.level === 1 ? 18.9 : next.level === 2 ? 17.4 : 15
  return 8
}

export class MarkdownTail {
  prefix: string = ''
  blocks: Block[] = []

  parse(text: string): Block[] {
    if (!text.startsWith(this.prefix) || text.includes('\r')) {
      this.prefix = ''
      this.blocks = []
    }
    if (text.includes('\r')) return markdown(text)
    const completed = this.blocks
    return completed.concat(markdown(text.slice(this.prefix.length), this))
  }
}

export function markdown(text: string, tail?: MarkdownTail): Block[] {
  const lines = text.split(/\r?\n/)
  const blocks: Block[] = []
  let boundary = 0
  let completed = 0
  for (let i = 0; i < lines.length; i++) {
    const line = lines[i]
    if (!line.trim()) {
      // 只冻结围栏外、已经收到换行符的空行之前的内容。
      if (tail && i < lines.length - 1) {
        boundary = i + 1
        completed = blocks.length
      }
      continue
    }
    const fence = /^ {0,3}(`{3,}|~{3,})(.*)$/.exec(line)
    if (fence) {
      const start = ++i
      const close = new RegExp('^ {0,3}' + fence[1][0] + '{' + fence[1].length + ',}\\s*$')
      while (i < lines.length && !close.test(lines[i])) i++
      blocks.push({ kind: 'code', text: lines.slice(start, i).join('\n'), language: fence[2].trim() })
      continue
    }
    if (line.includes('|') && lines[i + 1]?.includes('|')) {
      const header = cells(line)
      const rule = cells(lines[i + 1])
      if (rule.length && rule.length === header.length && rule.every((s: string) => /^:?-+:?$/.test(s))) {
        const start = i
        const rows: string[][] = [header]
        i++
        while (lines[i + 1]?.includes('|') && !/^\s*(`{3,}|~{3,})/.test(lines[i + 1])) {
          const row = cells(lines[++i]).slice(0, header.length)
          while (row.length < header.length) row.push('')
          rows.push(row)
        }
        const align = rule.map((s: string) => s.endsWith(':') ? (s.startsWith(':') ? 'center' : 'right') : 'left')
        blocks.push({ kind: 'table', text: lines.slice(start, i + 1).join('\n'), rows, align })
        continue
      }
    }
    const title = /^ {0,3}(#{1,6})\s+(.+)$/.exec(line)
    const item = /^(\s*)([-+*]|\d+[.)])\s+(.+)$/.exec(line)
    const prev = blocks[blocks.length - 1]
    if (title) {
      blocks.push({ kind: 'title', level: title[1].length, text: title[2].replace(/\s+#+\s*$/, '').trim() })
    } else if (item) {
      const depth = Math.floor(item[1].length / 2)
      const marker = item[2].length > 1 ? item[2].slice(0, -1) + '.' : ['•', '◦', '▪'][depth % 3]
      blocks.push({ kind: 'list', text: item[3].trim(), marker, level: depth })
    } else if (lines[i - 1]?.trim() && (prev?.kind === 'text' || prev?.kind === 'list')) {
      const hard = / {2,}$|\\$/.test(lines[i - 1])
      if (hard) prev.text = prev.text.replace(/\\$/, '')
      prev.text += (hard ? '\n' : ' ') + line.trim()
    } else {
      blocks.push({ kind: 'text', text: line.trim() })
    }
  }
  if (tail && boundary) {
    tail.prefix += lines.slice(0, boundary).join('\n') + '\n'
    tail.blocks = tail.blocks.concat(blocks.slice(0, completed))
  }
  return blocks
}

export interface Run { text: string; style: string }

export function inlineRuns(text: string): Run[] {
  return text.split(/(`[^`\n]+`|\*\*[^*]+\*\*|__[^_]+__|\*[^*\n]+\*|~~[^~]+~~)/g)
    .filter((s: string) => !!s).map((s: string): Run => {
      if (/^`[^`]+`$/.test(s)) return { text: s.slice(1, -1), style: 'code' }
      if (/^(\*\*|__).+\1$/.test(s)) return { text: s.slice(2, -2), style: 'bold' }
      if (/^~~.+~~$/.test(s)) return { text: s.slice(2, -2), style: 'strike' }
      if (/^\*[^*]+\*$/.test(s)) return { text: s.slice(1, -1), style: 'italic' }
      return { text: s, style: '' }
    })
}

export function tableTsv(rows: string[][]): string {
  return rows.map((row: string[]) => row.map((cell: string) =>
    inlineRuns(cell).map((run: Run) => run.text).join('').replace(/[\t\r\n]/g, ' ').trim()
  ).join('\t')).join('\n')
}

export function codeRuns(text: string, language: string): Run[] {
  const lang = language.toLowerCase().split(/\s+/)[0]
  if (text.length > 20000 || !/^(js|jsx|javascript|ts|tsx|typescript|arkts|json|jsonc|java|kt|kotlin|swift|c|cpp|go|rust|python|py|sh|bash)$/.test(lang)) {
    return [{ text, style: '' }]
  }
  const hash = /^(python|py|sh|bash)$/.test(lang)
  const pattern = hash ?
    /#[^\n]*|"(?:\\.|[^"\\\n])*"|'(?:\\.|[^'\\\n])*'|\b\w+\b/g :
    /\/\/[^\n]*|\/\*[\s\S]*?(?:\*\/|$)|"(?:\\.|[^"\\\n])*"|'(?:\\.|[^'\\\n])*'|`(?:\\.|[^`\\])*`|\b\w+\b/g
  const runs: Run[] = []
  let start = 0
  let match: RegExpExecArray | null
  while ((match = pattern.exec(text)) !== null) {
    const word = match[0]
    let style = ''
    if (/^[#/]/.test(word)) style = 'comment'
    else if (/^["'`]/.test(word)) style = 'string'
    else if (/^(true|false|null|undefined|True|False|None)$/.test(word)) style = 'literal'
    else if (/^\d|^(number|string|boolean|int|float|double|bool|void|any|unknown|String|Int|Boolean)$/.test(word)) style = 'number'
    else if (/^(const|let|var|function|class|interface|type|export|import|from|if|else|for|in|of|return|new|this|async|await|switch|case|break|continue|while|try|catch|throw|default|extends|public|private|static|as|def|elif|val|fun|func|fn|struct|package|enum)$/.test(word)) style = 'keyword'
    else if (text[pattern.lastIndex] === '(') style = 'function'
    if (!style) continue
    if (match.index > start) runs.push({ text: text.slice(start, match.index), style: '' })
    runs.push({ text: word, style })
    start = pattern.lastIndex
  }
  if (start < text.length) runs.push({ text: text.slice(start), style: '' })
  return runs
}

export function filePath(path: string): string {
  const parts = path.replace(/\\/g, '/').split('/')
  if (parts.some((s: string) => !s || s === '.' || s === '..')) throw Error('path')
  return parts.map((s: string) => encodeURIComponent(s)).join('/')
}

export interface ActivityGroup { title: string; rows: Activity[] }

export function activityGroups(items: Activity[], earlier: boolean): ActivityGroup[] {
  const result: ActivityGroup[] = []
  for (const row of items) {
    const date = row.at ? new Date(row.at) : new Date()
    const hour = date.getHours()
    const title = earlier ? dateKey(date) : hour < 6 ? '凌晨' : hour < 12 ? '上午' : hour < 18 ? '下午' : '晚上'
    const group = result.find((g: ActivityGroup) => g.title === title)
    if (group) group.rows.push(row)
    else result.push({ title, rows: [row] })
  }
  if (earlier) result.sort((a: ActivityGroup, b: ActivityGroup) => b.title.localeCompare(a.title))
  return result
}

export function activitySummary(row: Activity): string {
  const labels: Record<string, string> = {
    'pending': '需要批准', 'blocked': '需要输入', 'waiting': '等你回复', 'failed': '失败'
  }
  const label = labels[row.status]
  return label ? label + (row.summary ? ' · ' + row.summary : '') : row.summary
}

export interface Prompt { question: string; options: string[]; cursor: number }

export function parsePrompt(screen: string): Prompt | undefined {
  const lines = screen.split(/\r?\n/).map((s: string) => s.trim()).filter((s: string) => !!s)
  const options: string[] = []
  let cursor = -1
  let question = ''
  for (let i = 0; i < lines.length; i++) {
    const match = /^([❯›>→])?\s*(\d+)[.)]\s+(.+)$/.exec(lines[i])
    if (!match) continue
    if (Number(match[2]) !== options.length + 1 || /^\[.*?\]/.test(match[3])) return undefined
    if (!options.length) question = lines[i - 1] ?? ''
    if (match[1]) {
      if (cursor >= 0) return undefined
      cursor = options.length
    }
    options.push(match[3])
  }
  if (cursor < 0 || options.length < 2 || !question) return undefined
  return { question, options, cursor }
}

export function promptKeys(screen: string, latest: string, index: number): string[] {
  const prompt = parsePrompt(screen)
  if (!prompt || screen !== latest || index < 0 || index >= prompt.options.length) return []
  const keys: string[] = []
  for (let i = 0; i < Math.abs(index - prompt.cursor); i++) keys.push(index > prompt.cursor ? 'down' : 'up')
  keys.push('enter')
  return keys
}

export function replyFiles(row: Message): Part[] {
  const files: Part[] = []
  const paths = new Set<string>()
  const resources = row.metadata?.endResources
  if (!Array.isArray(resources)) return files
  for (const resource of resources) {
    const path = resource?.path
    if (resource?.type !== 'file' || typeof path !== 'string' || !/^\/[^/]/.test(path) || paths.has(path)) continue
    paths.add(path)
    files.push({ type: 'file', filename: path.split('/').pop(), url: '/api/files-abs-binary?path=' + encodeURIComponent(path) })
  }
  return files
}

export function downloadRoute(url: string): string {
  const path = url.replace(/^https?:\/\/(localhost|127\.0\.0\.1|\[::1\])(:\d+)?(?=\/api\/)/i, '')
  if (/^\/api\/(files-abs-binary|herdr\/file)\?path=[^&#\s]+$/.test(path) ||
    /^\/api\/herdr\/sent\?pane=[^&#\s]+&path=[^&#\s]+$/.test(path) ||
    /^\/api\/(gallery\/cache|herdr\/image)\/[\w-][\w.-]*$/.test(path)) return path
  if (/^\/api\/|^\/\/|[?#\x00-\x1f]/.test(path)) return ''
  const local = path.replace(/^file:\/\/(?=\/)/, '')
  if (!/^\/[^/]/.test(local)) return ''
  try {
    return '/api/files-abs-binary?path=' + encodeURIComponent(decodeURIComponent(local))
  } catch {
    return ''
  }
}
