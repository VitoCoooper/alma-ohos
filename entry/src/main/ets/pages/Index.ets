import { Settings } from '../Settings'
import { readPrefs, readPreview, savePreview } from '../Preferences'
import { ConnectionInfo, connectionInfo, PhonePrefs, phonePrefs, DesktopPrefs, desktopPrefs, settingsPatch } from '../Protocol'
import { ModelPicker } from '../ModelPicker'
import { Files } from '../Files'
import { AgentControls, AgentPrompt } from '../AgentControls'
import { LengthMetrics, KeyboardAvoidMode as Avoid } from '@kit.ArkUI'
import { pickFile } from '../Attachments'
import { http } from '@kit.NetworkKit'
import { Attachment, Transcript, ink, bg, glass, muted, panel, line, visible } from '../Transcript'
import { Handoff } from '../Handoff'
import { AgentSpace, Pane, Snapshot, FleetEvent, paneTitle, groupOf, AgentPage, AgentResponse, agentMessages, mergeItems,
  Activity, ActivityGroup, activityGroups, activitySummary, Day, Routine, Model, Models, ModelChange, ModelSettings, modelKey, modelName, clock, dayPath } from '../Protocol'
import { scanBarcode, scanCore } from '@kit.ScanKit'
import { common } from '@kit.AbilityKit'
import { deviceInfo } from '@kit.BasicServicesKit'
import { i18n } from '@kit.LocalizationKit'
import { Backend, Validation } from '../Backend'
import { loadHost, saveHost, forgetHost } from '../Store'
import { StreamState, mergeTail, groupChats, chatRowKey, threadList, PairingOffer, Part, Thread, Metadata, Message, ThreadEvent, parseLink, generate, applyEvent, prepend, moveThread,
  reconnectDelay } from '../Protocol'

interface Workspace {
  id: string
  name: string
}

interface Reading {
  id: string
  offset: number
  count: number
}

interface Retry {
  reading?: Reading
  delay: number
  project: string
  thread: string
  section: string
  pane: string
  space: string
  personal: string
  span: number
}

class ChatRows implements IDataSource {
  private rows: Thread[] = []
  private listeners: Set<DataChangeListener> = new Set()

  totalCount(): number { return this.rows.length }
  getData(index: number): Thread { return this.rows[index] }
  registerDataChangeListener(listener: DataChangeListener): void { this.listeners.add(listener) }
  unregisterDataChangeListener(listener: DataChangeListener): void { this.listeners.delete(listener) }

  replace(rows: Thread[]): void {
    this.rows = rows
    this.listeners.forEach((listener: DataChangeListener) => listener.onDataReloaded())
  }
}

interface EntryProps {
  title: string
  subtitle: string
  status: string
  rowId?: string
  click: () => void
}

@Builder
function EntryRow($$: EntryProps) {
  Row({ space: 8 }) {
    Column({ space: 4 }) {
      Text($$.title).fontColor(ink).fontSize(17).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      if ($$.subtitle) {
        Text($$.subtitle).fontColor(muted).fontSize(13).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      }
    }.alignItems(HorizontalAlign.Start).layoutWeight(1)
    if ($$.status === '工作中') {
      LoadingProgress().width(17).height(17).color(muted)
    } else if ($$.status) {
      Text($$.status).fontColor($$.status.startsWith('●') ? $r('app.color.warning') : muted).fontSize(13)
    }
    Image($r('app.media.ic_back')).width(16).height(16).opacity(0.65).rotate({ angle: 180 })
  }.height(68).width('100%').border({ width: { bottom: 0.5 }, color: line }).id($$.rowId ?? '').onClick($$.click)
}

@Entry
@Component
struct Index {
  @State private creating: boolean = false
  @State private online: boolean = false
  @State private busy: boolean = false
  @State private error: string = ''
  @State private pasting: boolean = false
  @State private link: string = ''
  @State private projects: Workspace[] = []
  @State @Watch('regroup') private project: string = ''
  @State @Watch('regroup') private threads: Thread[] = []
  @State private current?: Thread = undefined
  @State private messages: Message[] = []
  @State private draft: string = ''
  @State private generating: boolean = false
  @State private saved: boolean = false
  @State private earlier: number = 0
  @State private section: string = '对话'
  @State @Watch('regroup') private search: string = ''
  @State @Watch('regroup') private folded: string[] = []
  @State private fleet: Snapshot = { workspaces: [], tabs: [], panes: [] }
  @State private space: string = ''
  @State private pane: string = ''
  @State private personal: string = '今天'
  @State private span: number = 0
  @State private day?: Day = undefined
  @State private routines: Routine[] = []
  @State private models: Model[] = []
  @State private showSheet: boolean = false
  @State private sheet: string = ''
  @State private defaultId: string = ''
  @State private favorites: string[] = []
  @State private phone: PhonePrefs = phonePrefs('')
  @State private desktop: DesktopPrefs = desktopPrefs({})
  @State private settingsReady: boolean = false
  @State private loadingSettings: boolean = false
  private device?: ConnectionInfo
  private previewPairing: string = ''
  private logs: string[] = []
  private launched: boolean = false
  private stopFleet?: () => void
  private stopChat?: () => void
  private client?: Backend
  private seen: Map<string, StreamState> = new Map()
  private chatRows: ChatRows = new ChatRows()
  @State private emptyChats: boolean = true
  private listTag: string = ''
  private projectTag: string = ''
  private projectRequest: number = 0
  private listRequest: number = 0
  @State private refreshing: boolean = false
  @State private pulling: boolean = false
  private bottomTimer: number = -1
  private gapTimer: number = -1
  private modelRequest?: Promise<void>
  private firstVisible: number = 0
  private reading?: Reading
  private scroller: Scroller = new Scroller()
  @State private files: Part[] = []
  private pendingFiles: Map<string, Part[]> = new Map()
  private drafts: Map<string, string> = new Map()
  private revision: number = 0
  @State private follow: boolean = true
  private retryTimer: number = -1
  private redial?: () => void

  aboutToAppear(): void {
    this.getUIContext().setKeyboardAvoidMode(Avoid.RESIZE)
    try {
      this.phone = readPrefs(this.getUIContext().getHostContext() as common.UIAbilityContext)
    } catch {
      this.getUIContext().getPromptAction().showToast({ message: '无法读取手机设置' })
    }
    this.restore()
  }

  private log(message: string): void {
    this.logs.push(clock(new Date().toISOString()) + '  ' + message)
    if (this.logs.length > 50) this.logs.shift()
  }

  aboutToDisappear(): void {
    this.detach()
  }

  private cacheList(): void {
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext
    savePreview(context, this.previewPairing, this.threads).catch(() => this.log('列表缓存更新失败'))
  }

  private async restore(): Promise<void> {
    this.busy = true
    try {
      const offer = await loadHost()
      this.saved = !!offer
      if (offer) {
        this.connect(offer)
        return
      }
    } catch {
      this.error = '无法读取已保存的配对'
    }
    this.busy = false
  }

  private async scan(): Promise<void> {
    this.cancelRetry()
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext
      const result = await scanBarcode.startScanForResult(context, { scanTypes: [scanCore.ScanType.QR_CODE] })
      this.pair(result.originalValue)
    } catch {
      this.error = '未扫描到配对码'
    }
  }

  private pair(raw: string): void {
    try {
      const offer = parseLink(raw)
      offer.pairedAt = new Date().toISOString()
      this.logs = []
      this.link = ''
      this.pasting = false
      this.drafts.clear()
      this.pendingFiles.clear()
      this.connect(offer, undefined, true)
    } catch {
      this.error = '这不是 Alma 配对链接'
    }
  }

  private cancelRetry(): void {
    clearTimeout(this.retryTimer)
    this.redial = undefined
  }

  private detach(): void {
    this.cancelRetry()
    this.stopChat?.()
    this.stopFleet?.()
    this.showSheet = false
    this.section = '对话'
    this.fleet = { workspaces: [], tabs: [], panes: [] }
    this.device = undefined
    this.previewPairing = ''
    this.desktop = desktopPrefs({})
    this.settingsReady = false
    this.loadingSettings = false
    this.models = []
    this.defaultId = ''
    this.favorites = []
    this.routines = []
    this.day = undefined
    this.pane = ''
    this.space = ''
    this.search = ''
    const old = this.client
    this.client = undefined
    old?.close()
    this.revision++
    this.online = false
    this.creating = false
    this.current = undefined
    this.messages = []
    this.threads = []
    this.listTag = ''
    this.projectTag = ''
    this.refreshing = false
    this.pulling = false
    this.modelRequest = undefined
    this.clearStream()
    this.projects = []
    this.project = ''
    this.files = []
    this.draft = ''
    this.busy = false
  }

  private confirmForget(): void {
    this.getUIContext().showAlertDialog({
      title: '忘记此设备？', message: '需要重新扫描二维码才能再次连接。',
      primaryButton: { value: '取消', fontColor: ink, action: () => {} },
      secondaryButton: { value: '忘记此设备', fontColor: $r('app.color.error'), action: () => this.forget() }
    })
  }

  private async forget(): Promise<void> {
    try {
      await forgetHost()
      this.logs = []
      this.detach()
      this.cacheList()
      this.drafts.clear()
      this.pendingFiles.clear()
      this.saved = false
      this.error = ''
    } catch {
      this.getUIContext().getPromptAction().showToast({ message: '移除配对失败' })
    }
  }

  private captureReading(): Reading | undefined {
    if (this.follow || !this.current) return undefined
    if (this.reading) return this.reading
    if (!this.messages.length) return undefined
    const header = this.earlier > 0 ? 1 : 0
    const index = Math.max(header, this.firstVisible)
    const row = this.messages.filter(visible)[index - header]
    if (!row) return undefined
    return { id: row.id, offset: -this.scroller.getItemRect(index).y, count: this.messages.length }
  }

  private async connect(offer: PairingOffer, retry?: Retry, newPair: boolean = false): Promise<void> {
    this.detach()
    this.busy = true
    this.error = ''
    this.log(retry ? '重新连接中' : '连接中')
    const api = new Backend(offer)
    this.client = api
    this.previewPairing = offer.pairedAt ?? offer.assetRevision ?? ''
    if (!retry && !newPair && this.previewPairing && this.phone.launch === '对话') {
      this.threads = readPreview(this.getUIContext().getHostContext() as common.UIAbilityContext, this.previewPairing)
    }
    let opened = 0
    api.onDisconnect = () => {
      if (api !== this.client) return
      const resume: Retry | undefined = this.online ? {
        reading: this.captureReading(), delay: 0, project: this.project, thread: this.creating ? '' : this.current?.id ?? '', section: this.section,
        pane: this.pane, space: this.space, personal: this.personal, span: this.span
      } : retry
      if (this.current) this.saveDraft(this.current.id)
      this.detach()
      this.log(opened ? '连接已断开' : '连接失败')
      if (!resume) {
        this.error = '无法连接，请检查网络和配对链接'
        return
      }
      resume.delay = reconnectDelay(opened ? Date.now() - opened : 0, retry?.delay ?? 0)
      this.error = '连接已断开'
      this.redial = () => this.connect(offer, resume)
      this.retryTimer = setTimeout(this.redial, resume.delay)
    }
    api.onEvent = (event: ThreadEvent) => { if (api === this.client) this.receive(event) }
    try {
      await api.connect()
      if (api !== this.client) return
      const result = await Promise.all([api.request('/api/health'), this.list(api)])
      const health = JSON.parse(result[0]) as Record<string, string>
      if (health['status'] !== 'ok') throw Error('health')
      const rows = result[1]
      if (this.client !== api) return
      this.threads = rows
      this.device = connectionInfo(offer, health['name'])
      this.log(this.device.status)
      this.online = true
      opened = Date.now()
      this.busy = false
      if (retry) {
        this.project = retry.project
        this.space = retry.space
        if (retry.section === '个人助手') {
          this.section = retry.section
          this.personal = retry.personal
          this.span = retry.span
          if (!retry.thread) this.loadDay(retry.span)
        } else if (retry.section === 'Agent') this.switchTo('Agent')
        if (retry.pane) {
          this.openPane({ pane_id: retry.pane, workspace_id: retry.space, tab_id: '', agent_status: '' }, retry.reading)
        } else if (retry.thread) {
          const row = rows.find((t: Thread) => t.id === retry.thread && t.metadata?.gtdStatus !== 'archived')
          if (row) this.open(row, false, retry.reading)
          else if (retry.section === '个人助手') this.open({ id: retry.thread, title: 'Alma' }, false, retry.reading)
        }
      } else if (newPair) {
        try {
          await saveHost(offer)
          if (api === this.client) this.saved = true
        } catch {
          this.error = '无法保存配对'
        }
      }
      if (this.client !== api) return
      if (!retry && !this.launched) {
        this.launched = true
        if (this.phone.launch !== '对话') this.switchTo(this.phone.launch)
      }
      this.cacheList()
      this.refreshModels(api)
      await this.refreshProjects(api)
    } catch {
      api.close()
    }
  }

  private async refreshProjects(api: Backend): Promise<void> {
    const version = ++this.projectRequest
    const check = new Validation()
    check.tag = this.projectTag
    try {
      const raw = await api.request('/api/workspaces?includeWorktrees=true', undefined, http.RequestMethod.GET, check)
      if (api !== this.client || version !== this.projectRequest || check.unchanged) return
      const spaces = JSON.parse(raw) as Workspace[]
      if (!Array.isArray(spaces)) throw Error('projects')
      this.projectTag = check.tag
      this.projects = spaces
      if (this.project && !spaces.some((w: Workspace) => w.id === this.project)) this.project = ''
    } catch {
      if (api === this.client && version === this.projectRequest && !this.current) this.error = '项目加载失败'
    }
  }

  private async list(api: Backend): Promise<Thread[]> {
    const path = '/api/threads?fields=list&delta=1'
    const check = new Validation()
    const base = this.listTag
    check.tag = base
    const held = this.threads
    const raw = await api.request(path, undefined, http.RequestMethod.GET, check)
    if (check.unchanged) return this.threads
    let rows = threadList(raw, held, base)
    if (!rows && base && api === this.client) {
      check.tag = ''
      rows = threadList(await api.request(path, undefined, http.RequestMethod.GET, check), [], '')
    }
    if (!rows) throw Error('list')
    if (api === this.client && this.threads === held) this.listTag = check.tag
    return rows
  }

  private async refresh(): Promise<void> {
    const api = this.client
    if (!api || this.refreshing) return
    const request = ++this.listRequest
    this.refreshing = true
    if (this.error === '加载对话失败' || this.error === '项目加载失败') this.error = ''
    const held = this.threads
    try {
      const rows = await this.list(api)
      if (api !== this.client || request !== this.listRequest) return
      if (held === this.threads && held !== rows) {
        this.threads = rows
        this.cacheList()
      }
      await this.refreshProjects(api)
    } catch {
      if (api === this.client && !this.current && this.section === '对话') this.error = '加载对话失败'
    } finally {
      if (api === this.client && request === this.listRequest) {
        this.refreshing = false
        this.pulling = false
      }
    }
  }

  private async createThread(): Promise<void> {
    const api = this.client
    if (!api || this.busy) return
    const draftId = 'draft:' + this.project
    const version = ++this.revision
    this.open({ id: draftId, title: '新对话' }, true)
    this.busy = true
    try {
      const body: Record<string, string> = { 'title': '新对话' }
      if (this.project) body['workspaceId'] = this.project
      const row = JSON.parse(await api.request('/api/threads', JSON.stringify(body))) as Thread
      if (!row.id) throw Error('thread')
      if (this.client !== api) return
      this.listTag = ''
      this.threads = [row].concat(this.threads.filter((t: Thread) => t.id !== row.id))
      if (version !== this.revision) return
      this.drafts.delete(draftId)
      this.pendingFiles.delete(draftId)
      this.current = row
      this.creating = false
      this.busy = false
    } catch {
      if (version === this.revision) {
        this.onBackPress()
        this.error = '新建对话失败，已保留草稿'
      }
    }
  }

  private open(row: Thread, creating: boolean = false, reading?: Reading): void {
    this.creating = creating
    this.clearStream()
    this.current = row
    this.earlier = 0
    this.files = this.pendingFiles.get(row.id) ?? []
    this.draft = this.drafts.get(row.id) ?? ''
    this.reading = reading
    this.follow = !reading
    this.generating = !!row.isGenerating
    this.messages = []
    this.error = ''
    if (!creating) this.loadMessages()
  }

  private async loadMessages(older: boolean = false, reconcile: boolean = false): Promise<void> {
    const api = this.client
    if (!api || !this.current || this.creating) return
    if (this.pane) return this.loadAgent(api, older)
    const version = ++this.revision
    this.busy = true
    try {
      const query = older ? '?before=' + encodeURIComponent(this.messages[0].id) + '&limit=100' :
        '?tail=' + (reconcile ? 40 : Math.max(40, this.messages.length, (this.reading?.count ?? 0) + 40))
      const path = '/api/threads/' + encodeURIComponent(this.current.id) + query
      const thread = JSON.parse(await api.request(path)) as Thread
      if (version !== this.revision) return
      if (thread.id !== this.current?.id) throw Error('thread')
      if (older) {
        this.earlier = thread.messagesOffset ?? 0
        const rows = thread.messages ?? []
        this.messages = prepend(rows, this.messages)
        this.follow = false
        return
      }
      const merged = reconcile ? mergeTail(this.messages, thread, this.earlier) : thread.messages ?? []
      if (!merged) return this.loadMessages()
      if (!reconcile || (thread.messagesOffset ?? 0) <= this.earlier) this.earlier = thread.messagesOffset ?? 0
      this.current = thread
      this.generating = !!thread.isGenerating
      this.clearStream()
      this.messages = merged
      this.bottom()
    } catch {
      if (version === this.revision) this.error = '消息加载失败'
    } finally {
      if (version === this.revision) this.busy = false
    }
  }

  private clearStream(): void {
    this.seen.clear()
    clearTimeout(this.gapTimer)
    clearTimeout(this.bottomTimer)
    this.gapTimer = -1
    this.bottomTimer = -1
  }

  private bottom(): void {
    if ((!this.follow && !this.reading) || this.bottomTimer !== -1) return
    this.bottomTimer = setTimeout(() => {
      this.bottomTimer = -1
      if (!this.current) return
      const anchor = this.reading
      this.reading = undefined
      if (anchor) {
        const index = this.messages.filter(visible).findIndex((m: Message) => m.id === anchor.id)
        this.scroller.scrollToIndex(index < 0 ? 0 : index + (this.earlier > 0 ? 1 : 0), false, ScrollAlign.START,
          { extraOffset: LengthMetrics.vp(index < 0 ? 0 : anchor.offset) })
      } else if (this.follow) this.scroller.scrollEdge(Edge.Bottom)
    }, 30)
  }

  private receive(event: ThreadEvent): void {
    if (['workspace_created', 'workspace_updated', 'workspace_deleted'].includes(event.type)) {
      if (this.client) this.refreshProjects(this.client)
      return
    }
    if (event.type === 'thread_workspace_set') {
      this.listTag = ''
      moveThread(this.threads, event.data)
      this.threads = this.threads.slice()
      return
    }
    if (['generation_started', 'generation_completed', 'generation_stopped', 'generation_error'].includes(event.type)) {
      const t = this.threads.find((row: Thread) => row.id === (event.data.threadId ?? event.data.id))
      if (t) {
        this.listTag = ''
        t.isGenerating = event.type === 'generation_started'
        this.threads = this.threads.slice()
      }
    }
    if (this.section === '个人助手' && !this.current && event.type === 'personal_state_changed' &&
      !this.busy && this.personal === '今天') this.loadDay(this.span)
    if (this.pane || !this.current || (event.data.threadId ?? event.data.id) !== this.current.id) return
    if (['generation_completed', 'generation_stopped', 'generation_error'].includes(event.type)) {
      this.generating = false
      if (event.type === 'generation_error') this.error = '生成失败'
      this.loadMessages(false, event.type === 'generation_completed')
      return
    }
    if (event.type === 'generation_started') this.generating = true
    if (['message_deleted', 'thread_messages_reloaded', 'message_rollback'].includes(event.type)) {
      this.loadMessages()
      return
    }
    const updated = applyEvent(this.messages, event, this.seen)
    if (event.type === 'message_delta' && this.gapTimer === -1 &&
      (!this.seen.has(event.data.messageId) || this.seen.get(event.data.messageId)?.pending.size)) {
      const id = event.data.messageId
      this.gapTimer = setTimeout(() => {
        this.gapTimer = -1
        if (!this.busy && (this.seen.get(id)?.pending.size || !this.messages.some((m: Message) => m.id === id))) {
          this.loadMessages(false, true)
        }
      }, 750)
    }
    if (updated !== this.messages) {
      this.messages = updated
      this.bottom()
    }
  }

  private saveDraft(id: string): void {
    if (this.draft) this.drafts.set(id, this.draft)
    else this.drafts.delete(id)
    if (this.files.length) this.pendingFiles.set(id, this.files)
    else this.pendingFiles.delete(id)
    this.files = []
  }

  @Builder
  attachmentMenu() {
    Menu() {
      ForEach(['照片和视频', '拍照', '选择文件'], (source: string) => {
        MenuItem({ content: source }).enabled(source === '选择文件' || this.chosen()?.capabilities?.vision !== false)
          .onClick(() => this.attach(source))
      })
    }
  }

  private async attach(source: string): Promise<void> {
    const version = this.revision
    try {
      const file = await pickFile(source, this.getUIContext().getHostContext() as common.UIAbilityContext)
      if (file && version === this.revision) this.files = this.files.concat([file])
    } catch (err) {
      if (version === this.revision) this.error = (err as Error).message === 'limit' ? '文件不能超过 20 MB' : '读取文件失败'
    }
  }

  private async send(): Promise<void> {
    const thread = this.current
    const api = this.client
    if (!thread || !api || this.busy) return
    if (this.pane) {
      const text = this.draft.trim()
      if (!text) return
      this.busy = true
      this.error = ''
      const params: Record<string, string> = { 'target': this.pane, 'text': text }
      try {
        const result = JSON.parse(await api.request('/api/herdr/rpc', JSON.stringify({ method: 'agent.prompt', params }))) as AgentResponse
        if (result.error) throw Error('prompt')
        if (api === this.client && this.current?.id === thread.id && text === this.draft.trim()) this.draft = ''
      } catch {
        if (api === this.client && this.current?.id === thread.id) this.error = '发送状态未知，请先核对对话'
      } finally {
        if (api === this.client && this.current?.id === thread.id) this.busy = false
      }
      return
    }
    const stop = this.generating
    if (!stop && !this.draft.trim() && !this.files.length) return
    const text = this.draft
    const sent = this.files
    const command = stop ? JSON.stringify({ type: 'stop_generation', data: { 'threadId': thread.id } as Record<string, string> }) :
      generate(thread, text, i18n.getTimeZone().getID(), this.files, this.chosen())
    this.generating = true
    this.error = ''
    try {
      await api.send(command)
      if (api !== this.client || thread.id !== this.current?.id) return
      if (!stop && this.draft === text) {
        this.draft = ''
        this.drafts.delete(thread.id)
      }
      if (!stop) {
        this.files = this.files.filter((file: Part) => !sent.includes(file))
        this.pendingFiles.delete(thread.id)
      }
      this.follow = true
      this.bottom()
    } catch {
      if (api !== this.client || thread.id !== this.current?.id) return
      this.generating = stop
      this.error = '发送状态未知，请先核对对话'
    }
  }

  onBackPress(): boolean {
    if (this.pasting) {
      this.pasting = false
      this.link = ''
      return true
    }
    if (!this.current) {
      if (this.section === '对话') return false
      this.switchTo('对话')
      return true
    }
    this.stopChat?.()
    this.clearStream()
    this.pane = ''
    this.saveDraft(this.current.id)
    this.creating = false
    this.current = undefined
    this.messages = []
    this.revision++
    this.busy = false
    this.error = ''
    if (this.section === '对话') this.refresh()
    else if (this.section === '个人助手') this.loadDay(this.span)
    return true
  }

  @Builder
  pairing() {
    Blank()
    Image($r('app.media.app_icon')).width(88).height(88).borderRadius(22).backgroundColor(Color.White)
    Text($r('app.string.app_name')).fontSize(34).fontWeight(FontWeight.Bold).margin({ top: 28 })
    Text('把电脑上的 Agent 装进口袋。').fontSize(17).opacity(0.65).margin({ top: 6 })
    Blank()
    if (this.busy) {
      LoadingProgress().width(36).height(36)
    } else if (this.pasting) {
      TextInput({ placeholder: 'alma://connect?…', text: this.link })
        .type(InputType.Password).onChange(value => this.link = value)
      Row({ space: 20 }) {
        Button('取消').backgroundColor(glass).fontColor(ink).onClick(() => this.onBackPress())
        Button('连接').backgroundColor(ink).fontColor(panel).onClick(() => this.pair(this.link))
      }.margin(12)
    } else {
      if (this.saved || this.redial) {
        Button('重新连接').backgroundColor(glass).fontColor(ink).onClick(() => {
          if (this.redial) this.redial()
          else this.restore()
        }).margin(12)
      }
      Button('扫描二维码').backgroundColor(ink).fontColor(panel).width('100%').height(64).borderRadius(14)
        .onClick(() => this.scan())
      Text('粘贴配对链接').fontSize(15).padding(12).onClick(() => {
        this.cancelRetry()
        this.pasting = true
      })
    }
    Text('在电脑上打开 Alma → 设置 → 远程访问。').fontSize(13).opacity(0.6).margin({ top: 18, bottom: 24 })
  }

  private switchTo(section: string): void {
    const api = this.client
    if (!api) return
    this.stopFleet?.()
    this.section = section
    this.error = ''
    this.search = ''
    this.folded = []
    this.revision++
    this.busy = false
    if (section === '对话') {
      this.refresh()
    } else if (section === 'Agent') {
      this.busy = true
      this.stopFleet = api.listen('/ws/herdr', (raw: string) => {
        try {
          const e = JSON.parse(raw) as FleetEvent
          if (e.type === 'herdr' && e.online === false) throw Error('offline')
          if (e.type !== 'snapshot' || !e.snapshot) return
          this.fleet = e.snapshot
          if (!this.current) this.error = ''
        } catch {
          this.fleet = { workspaces: [], tabs: [], panes: [] }
          this.error = 'Agent 未连接'
        }
        if (!this.current) this.busy = false
      })
    } else {
      this.personal = '今天'
      this.loadDay(0)
    }
  }

  private openPane(p: Pane, reading?: Reading): void {
    this.revision++
    this.pane = p.pane_id
    this.open({ id: 'herdr:' + this.pane, title: paneTitle(p, this.fleet), model: p.agent }, false, reading)
  }

  private async loadAgent(api: Backend, older: boolean): Promise<void> {
    const version = this.revision
    const query = 'pane=' + encodeURIComponent(this.pane)
    this.busy = true
    try {
      const raw = await api.request('/api/herdr/chat?' + query + '&limit=' + ((this.reading?.count ?? 0) + 60) + (older ? '&before=' + this.earlier : ''))
      if (this.revision !== version) return
      const page = (JSON.parse(raw) as AgentResponse).page
      if (!page) throw Error('missing')
      this.earlier = page.start
      const rows = agentMessages(page.items ?? [])
      if (older) {
        this.follow = false
        this.messages = prepend(rows, this.messages)
        return
      }
      this.messages = rows
      this.bottom()
      this.stopChat?.()
      this.stopChat = api.listen('/ws/herdr/chat?' + query + '&from=' + page.end, (data: string) => {
        if (version !== this.revision || api !== this.client) return
        try {
          const update = JSON.parse(data) as AgentPage
          if (update.type === 'items') {
            this.messages = mergeItems(this.messages, update.items ?? [])
            this.bottom()
          }
        } catch {
          this.error = 'Agent 对话连接中断'
        }
      })
    } catch {
      if (version === this.revision) this.error = '消息加载失败'
    } finally {
      if (version === this.revision) this.busy = false
    }
  }

  private async loadDay(span: number): Promise<void> {
    const api = this.client
    if (!api) return
    const version = ++this.revision
    this.day = undefined
    this.span = span
    this.busy = true
    this.error = ''
    this.folded = ['无需关注']
    try {
      const jobs = this.personal === '例行任务'
      const raw = await api.request(jobs ? '/api/cron/jobs' : dayPath(span, new Date()))
      if (version !== this.revision) return
      if (jobs) this.routines = JSON.parse(raw) as Routine[] ?? []
      else this.day = JSON.parse(raw) as Day
    } catch {
      if (version === this.revision) this.error = '个人助手加载失败'
    } finally {
      if (version === this.revision) this.busy = false
    }
  }

  private async personalTab(tab: string): Promise<void> {
    const api = this.client
    if (!api || this.busy) return
    if (tab !== '聊天') {
      this.personal = tab
      this.loadDay(this.span)
      return
    }
    this.busy = true
    const version = this.revision
    try {
      const result = JSON.parse(await api.request('/api/personal')) as Day
      if (version !== this.revision) return
      if (!result.threadId) throw Error('missing')
      this.open({ id: result.threadId, title: 'Alma' })
    } catch {
      if (version === this.revision) {
        this.error = '个人助手对话不可用'
        this.busy = false
      }
    }
  }

  private chosen(): Model | undefined {
    return this.models.find((m: Model) => modelKey(m) === (this.current?.model || this.defaultId))
  }

  private modelTitle(): string {
    if (this.pane) return 'Agent'
    const m = this.chosen()
    return m ? modelName(m) : (this.current?.model || this.defaultId).split(':').pop() || '模型'
  }

  private refreshModels(api: Backend): Promise<void> {
    if (!this.modelRequest) {
      this.modelRequest = this.fetchModels(api).finally(() => {
        if (api === this.client) this.modelRequest = undefined
      })
    }
    return this.modelRequest
  }

  private async fetchModels(api: Backend): Promise<void> {
    try {
      const result = JSON.parse(await api.request('/api/models')) as Models
      if (api !== this.client) return
      if (Array.isArray(result.data)) this.models = result.data.filter((m: Model) => !!m.providerId && !!m.id)
    } catch {
      // 模型列表不可用时仍可读取对话设置。
    }
    if (api === this.client) await this.refreshSettings()
  }

  private async refreshSettings(): Promise<void> {
    const api = this.client
    if (!api || this.loadingSettings) return
    this.loadingSettings = true
    try {
      const settings = JSON.parse(await api.request('/api/settings')) as ModelSettings
      if (api !== this.client) return
      this.favorites = settings.favoriteModels ?? []
      this.defaultId = settings.chat?.defaultModel ?? ''
      this.desktop = desktopPrefs(settings)
      this.settingsReady = true
    } catch {
      if (api === this.client) this.settingsReady = false
    } finally {
      if (api === this.client) this.loadingSettings = false
    }
  }

  private async saveDesktop(next: DesktopPrefs): Promise<void> {
    const api = this.client
    if (!api || !this.settingsReady || this.loadingSettings) throw Error('offline')
    const before = this.desktop
    const patch = settingsPatch(before, next)
    if (patch === '{}') return
    this.loadingSettings = true
    try {
      const raw = await api.request('/api/settings', patch, http.RequestMethod.PUT)
      const actual = desktopPrefs(JSON.parse(raw) as ModelSettings)
      if (api !== this.client || settingsPatch(before, actual) !== patch) throw Error('settings')
      this.desktop = actual
    } catch {
      if (api === this.client) {
        this.loadingSettings = false
        await this.refreshSettings()
      }
      throw Error('settings')
    } finally {
      if (api === this.client) this.loadingSettings = false
    }
  }

  private async showModels(): Promise<void> {
    if (!this.client || this.pane || this.busy || this.generating) return
    if (this.models.length) {
      this.present('模型')
      this.refreshModels(this.client)
      return
    }
    const version = this.revision
    this.error = ''
    this.busy = true
    await this.refreshModels(this.client)
    if (version !== this.revision) return
    this.busy = false
    if (this.generating) return
    if (!this.models.length) this.error = '模型加载失败'
    else this.present('模型')
  }

  private async saveModel(patch: ModelChange): Promise<void> {
    const api = this.client
    const thread = this.current
    if (!api || !thread || this.generating) throw Error('unavailable')
    await api.request('/api/threads/' + encodeURIComponent(thread.id), JSON.stringify(patch), http.RequestMethod.PUT)
    if (api !== this.client || thread.id !== this.current?.id) return
    if (patch.model) this.current.model = patch.model
    if (patch.reasoningEffort) this.current.reasoningEffort = patch.reasoningEffort
    if (patch.fastMode !== undefined) {
      this.current.fastMode = patch.fastMode
      const meta: Metadata = this.current.metadata ?? {}
      meta.ultrafast = !!patch.metadata?.ultrafast
      this.current.metadata = meta
    }
  }

  private matches(value: string): boolean {
    return value.toLowerCase().includes(this.search.trim().toLowerCase())
  }

  private regroup(): void {
    const groups = groupChats(this.threads, this.project, this.search)
    const titles = ['收藏', '工作中', '对话']
    const rows: Thread[] = []
    groups.forEach((group: Thread[], i: number) => {
      if (!group.length) return
      rows.push({ id: '', title: titles[i] })
      if (!this.folded.includes(titles[i])) rows.push(...group)
    })
    this.emptyChats = !rows.length
    this.chatRows.replace(rows)
  }

  private agents(group: string): Pane[] {
    return (this.fleet.panes ?? []).filter((p: Pane) => !!p.agent && !p.parent_pane_id &&
      (!this.space || this.space === p.workspace_id) && groupOf(p.agent_status) === group &&
      this.matches(paneTitle(p, this.fleet) + ' ' + (p.turn_title ?? '')))
  }

  private toggle(name: string): void {
    this.folded = this.folded.includes(name) ? this.folded.filter((s: string) => s !== name) : this.folded.concat(name)
  }

  @Builder
  menu() {
    Menu() {
      ForEach(['对话', 'Agent', '个人助手'], (name: string) => {
        MenuItem({ content: name }).onClick(() => this.switchTo(name))
      })
      MenuItem({ content: '刷新' }).onClick(() => this.switchTo(this.section))
      MenuItem({ content: '设置' }).onClick(() => this.present('设置'))
      MenuItem({ content: '移除配对' }).onClick(() => this.confirmForget())
    }
  }

  @Builder
  header() {
    Stack({ alignContent: Alignment.End }) {
      Row() {
        Button() { Image($r('app.media.ic_settings')).width(23).height(23) }
          .width(48).height(48).padding(0).backgroundColor(glass).accessibilityText('设置')
          .id('open.settings').onClick(() => this.present('设置'))
        Blank()
      }.width('100%')
      Row({ space: 6 }) {
        Text(this.section).fontColor(ink).fontWeight(FontWeight.Medium).fontSize(18)
        Image($r('app.media.ic_down')).width(14).height(14)
        Row().width(6).height(6).borderRadius(3).backgroundColor('#79AB99')
      }.height(44).justifyContent(FlexAlign.Center).width('52%').margin({ right: '24%' }).bindMenu(this.menu())
      Row() {
        Button() { Image($r('app.media.ic_more')).width(22).height(22) }
          .width(48).height(48).padding(0).backgroundColor(Color.Transparent).accessibilityText('更多').bindMenu(this.menu())
        Button() { Image($r('app.media.ic_plus')).width(22).height(22) }
          .width(48).height(48).padding(0).backgroundColor(Color.Transparent)
          .accessibilityText(this.section === '对话' ? '新对话' : '新建 Agent').enabled(!this.busy).onClick(() => {
            if (this.section === '对话') this.createThread()
            else this.present('Agent')
          })
      }.backgroundColor(glass).borderRadius(26)
    }.width('100%').height(62)
  }

  private selected(id: string): boolean {
    return (this.section === '对话' ? this.project : this.space) === id
  }

  @Builder
  chip(label: string, id: string) {
    Button(label).fontSize(14).fontWeight(FontWeight.Medium).height(33)
      .padding({ left: 14, right: 14 }).fontColor(this.selected(id) ? bg : ink)
      .backgroundColor(this.selected(id) ? ink : glass).onClick(() => {
        if (this.section === '对话') this.project = id
        else this.space = id
      })
  }

  @Builder
  group(name: string) {
    Row() {
      Text(name).fontColor(muted).fontSize(14).fontWeight(FontWeight.Medium)
      Blank()
      Image($r('app.media.ic_down')).width(16).height(16).opacity(0.65)
        .rotate({ angle: this.folded.includes(name) ? -90 : 0 })
    }.height(46).width('100%').margin({ top: 10 }).onClick(() => this.toggle(name))
  }

  @Builder
  agentGroup(name: string) {
    if (this.agents(name).length) {
      this.group(name)
      if (!this.folded.includes(name)) {
        ForEach(this.agents(name), (p: Pane) => {
          EntryRow({ title: paneTitle(p, this.fleet), subtitle: p.agent + ' · ' + (p.turn_title || p.workspace_id),
            status: name === '需要你' ? (p.blocked_kind === 'approve' ? '● 需要批准' : '● 等待回答') :
            name === '工作中' ? name : '', click: () => this.openPane(p) })
        }, (p: Pane) => p.pane_id + paneTitle(p, this.fleet) + p.turn_title + p.agent_status)
      }
    }
  }

  @Builder
  sidebar() {
    if (this.online) {
      this.header()
    } else {
      Row({ space: 8 }) {
        LoadingProgress().width(18).height(18).color(muted)
        Text('正在同步对话').fontSize(15).fontColor(muted)
      }.height(62).id('chat.sync')
    }
    Scroll() {
      Row({ space: 8 }) {
        if (this.section === '对话') {
          this.chip('全部', '')
          ForEach(this.projects, (w: Workspace) => {
            this.chip(w.name, w.id)
          }, (w: Workspace) => w.id + w.name)
        } else {
          this.chip('全部', '')
          ForEach(this.fleet.workspaces, (w: AgentSpace) => {
            this.chip(w.label || w.workspace_id, w.workspace_id)
          }, (w: AgentSpace) => w.workspace_id + w.label)
        }
      }
    }.scrollable(ScrollDirection.Horizontal).width('100%').align(Alignment.Start).margin({ top: 12, bottom: 8 })
    Refresh({ refreshing: $$this.pulling }) {
      if (this.section === '对话') {
        List() {
          LazyForEach(this.chatRows, (row: Thread) => {
            ListItem() {
              if (row.id) {
                EntryRow({ title: row.title || '新对话',
                  subtitle: this.projects.find((w: Workspace) => w.id === row.workspaceId)?.name ||
                    row.model?.split(':').pop() || '',
                  status: row.isGenerating ? '工作中' : clock(row.updatedAt),
                  click: () => this.open(row), rowId: 'thread-' + row.id })
              } else {
                this.group(row.title)
              }
            }
          }, (t: Thread) => chatRowKey(t))
          if (!this.refreshing && this.emptyChats) {
            ListItem() { Text(this.search ? '无搜索结果' : '暂无对话').fontColor(muted).padding(30) }
          }
        }.height('100%').width('100%')
      } else {
        Scroll() {
          Column() {
            this.agentGroup('需要你')
            this.agentGroup('工作中')
            this.agentGroup('已处理')
            if (!this.busy && this.emptyList()) {
              Text(this.search ? '无搜索结果' : '暂无对话').fontColor(muted).padding(30)
            }
          }.width('100%')
        }.align(Alignment.Top).height('100%')
      }
    }.layoutWeight(1).onRefreshing(() => {
      if (this.section === '对话') this.refresh()
      else {
        this.pulling = false
        this.switchTo('Agent')
      }
    })
    Search({ value: this.search, placeholder: '搜索' }).height(48).backgroundColor(glass).fontColor(ink)
      .placeholderColor(muted).searchIcon({ color: ink }).margin({ top: 8, bottom: 10 })
      .onChange(value => this.search = value)
  }

  private emptyList(): boolean {
    return !['需要你', '工作中', '已处理'].some((g: string) => this.agents(g).length > 0)
  }

  private async changeRoutine(r: Routine, run: boolean): Promise<void> {
    const api = this.client
    if (!api || this.busy) return
    const version = this.revision
    this.busy = true
    try {
      const path = '/api/cron/jobs/' + encodeURIComponent(r.id)
      await api.request(path + (run ? '/run' : '/toggle'), run ? '{}' : JSON.stringify({ enabled: !r.enabled }))
      if (version !== this.revision) return
      if (run) this.getUIContext().getPromptAction().showToast({ message: '已请求运行' })
      this.loadDay(this.span)
    } catch {
      if (version === this.revision) {
        this.error = '操作未确认，请刷新后核对'
        this.busy = false
      }
    }
  }

  private routineDialog(r: Routine): void {
    this.getUIContext().showAlertDialog({
      title: r.name, message: r.schedule + '\n' + (r.lastRunResult || ''),
      buttons: [
        { value: '取消', fontColor: ink, action: () => {} },
        { value: r.enabled ? '停用' : '启用', fontColor: ink, action: () => this.changeRoutine(r, false) },
        { value: '立即运行', fontColor: ink, action: () => this.changeRoutine(r, true) }
      ]
    })
  }

  private activity(row: Activity): void {
    const id = row.runThreadId || row.threadId
    if (row.herdrPaneId) {
      this.openPane({ pane_id: row.herdrPaneId, tab_id: '', workspace_id: '', agent_status: '', label: row.title })
    } else if (id) {
      this.open({ id, title: row.title })
    } else {
      this.getUIContext().showAlertDialog({ title: row.title, message: row.summary || row.status })
    }
  }

  @Builder
  activities(label: string, rows: Activity[]) {
    if (rows.length) {
      this.group(label)
      if (!this.folded.includes(label)) {
        Column() {
          ForEach(rows, (row: Activity) => {
            EntryRow({ title: row.title, subtitle: activitySummary(row), status: clock(row.at), click: () => this.activity(row) })
          })
        }.padding({ left: 14, right: 14 }).backgroundColor(panel).borderRadius(20).clip(true)
      }
    }
  }

  @Builder
  assistant() {
    Stack() {
      Row() {
        Button() { Image($r('app.media.ic_back')).width(22).height(22) }
          .width(48).height(48).padding(0).backgroundColor(panel).accessibilityText('返回对话')
          .onClick(() => this.switchTo('对话'))
        Blank()
        Button() { Image($r('app.media.ic_more')).width(22).height(22) }
          .width(48).height(48).padding(0).backgroundColor(panel).accessibilityText('更多').bindMenu(this.menu())
      }.width('100%')
      Image($r('app.media.mascot_still')).objectFit(ImageFit.Contain).width(74).height(74).borderRadius(37).backgroundColor(panel)
    }.width('100%')
    Row() {
      ForEach(['聊天', '今天', '例行任务'], (tab: string) => {
        Button(tab).fontSize(14).height(32).fontColor(ink).backgroundColor(this.personal === tab ? $r('app.color.selected') : panel)
          .onClick(() => this.personalTab(tab))
      })
    }.backgroundColor(panel).borderRadius(24).padding(3).margin({ bottom: 14 })
    Scroll() {
      Column() {
        if (this.busy) {
          LoadingProgress().color(ink).width(26).height(26)
        } else if (this.personal === '例行任务') {
          ForEach(this.routines, (r: Routine) => {
            EntryRow({ title: r.name, subtitle: r.schedule, status: r.enabled ? '已启用' : '已停用', click: () => this.routineDialog(r) })
          })
          if (!this.routines.length) { Text('暂无例行任务').fontColor(muted) }
        } else if (this.day) {
          Text(this.dayTitle()).fontSize(24).fontWeight(FontWeight.Bold).fontColor(ink)
          Text((this.day.attention?.length ?? 0) + ' 项待处理 · ' + (this.day.items?.length ?? 0) +
            ' 项动态 · ' + this.day.running + ' 项进行中').fontColor(muted).fontSize(14).margin({ top: 6, bottom: 14 })
          Row() {
            ForEach(['今天', '昨天', '更早'], (s: string, i: number) => {
              Button(s).fontSize(14).height(33).fontColor(ink).backgroundColor(this.span === i ? glass : panel)
                .fontColor(this.span === i ? ink : muted).onClick(() => this.loadDay(i))
            })
          }.backgroundColor(panel).borderRadius(20)
          this.activities('需要你', this.day.attention ?? [])
          ForEach(activityGroups(this.day.items ?? [], this.span === 2), (g: ActivityGroup) => {
            this.activities(g.title, g.rows)
          })
          this.activities('无需关注', this.day.quiet ?? [])
          if (!this.day.attention?.length && !this.day.items?.length) {
            Text('暂无动态').fontColor(muted).margin({ top: 24 })
          }
        }
      }.width('100%').alignItems(HorizontalAlign.Start)
    }.align(Alignment.Top).layoutWeight(1)
  }

  private dayTitle(): string {
    const d = new Date()
    d.setDate(d.getDate() - this.span)
    return this.span === 2 ? '更早' : (d.getMonth() + 1) + '月' + d.getDate() + '日  星期' + '日一二三四五六'.charAt(d.getDay())
  }

  @Builder
  chat() {
    Row({ space: 10 }) {
      Button() { Image($r('app.media.ic_back')).width(22).height(22) }
        .width(48).height(48).padding(0).backgroundColor(glass).accessibilityText('返回')
        .onClick(() => this.onBackPress())
      Column({ space: 2 }) {
        Text(this.current?.title || '新对话').fontColor(ink).fontSize(15).fontWeight(FontWeight.Medium)
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(this.modelTitle()).fontColor(muted)
          .fontSize(12).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      }.layoutWeight(1).padding({ left: 14, right: 14, top: 6, bottom: 6 }).backgroundColor(glass).borderRadius(26)
        .id('chat.models').onClick(() => this.showModels())
      Button() { Image($r('app.media.ic_more')).width(22).height(22) }
        .width(48).height(48).padding(0).backgroundColor(glass).accessibilityText('更多')
        .enabled(!this.creating).bindMenu(this.chatMenu())
    }.height(62).width('100%').id('chat-' + this.current?.id)
    if (this.busy) { LoadingProgress().color(muted).width(22).height(22) }
    Stack({ alignContent: Alignment.Bottom }) {
      List({ space: 17, scroller: this.scroller }) {
        if (this.earlier > 0 && this.messages.length > 0) {
          ListItem() {
            Button('加载更早的消息').fontColor(ink).backgroundColor(glass).enabled(!this.busy).onClick(() => this.loadMessages(true))
          }
        }
        Repeat<Message>(this.messages).each((row: RepeatItem<Message>) => {
          if (visible(row.item)) {
            ListItem() { Transcript({ api: this.client, row: row.item, defaults: this.desktop,
                streaming: this.generating && row.index === this.messages.length - 1 }) }
          }
        }).key((m: Message) => m.id)
        if (this.generating) {
          ListItem() {
            Row({ space: 7 }) {
              LoadingProgress().color(muted).width(16).height(16)
              Text('工作中…').fontSize(14).fontColor(muted)
            }
          }
        }
      }.height('100%').width('100%').maintainVisibleContentPosition(true)
        .onScrollIndex((first: number) => { this.firstVisible = first })
        .onReachEnd(() => { if (!this.reading && this.messages.length) this.follow = true })
        .onScrollFrameBegin((offset: number) => {
          if (offset < 0) this.follow = false
          return { offsetRemain: offset }
        })
      if (!this.follow && this.messages.length) {
        Button() { Image($r('app.media.ic_down')).width(20).height(20) }
          .width(48).height(48).padding(0).backgroundColor(glass).accessibilityText('回到最新消息')
          .id('chat.follow').onClick(() => {
            this.reading = undefined
            this.follow = true
            this.bottom()
          })
      }
    }.layoutWeight(1).width('100%').margin({ top: 10, bottom: 10 })
    if (this.pane && this.fleet.panes?.some((p: Pane) => p.pane_id === this.pane &&
      p.agent_status === 'blocked' && p.blocked_kind === 'ask')) {
      AgentPrompt({ api: this.client, pane: this.pane, terminal: () => this.present('终端') })
    } else if (this.pane && this.fleet.panes?.some((p: Pane) => p.pane_id === this.pane && p.agent_status === 'blocked')) {
      Button('在终端查看请求').fontColor(ink).backgroundColor(glass).onClick(() => this.present('终端')).margin({ bottom: 8 })
    }
    if (!this.creating && !this.pane && this.client && this.current) {
      Handoff({ api: this.client, thread: this.current.id })
    }
    Column() {
      if (this.files.length) {
        Scroll() {
          Row({ space: 6 }) {
            ForEach(this.files, (file: Part, i: number) => {
              Attachment({ file: this.files[i], pending: true, remove: () => {
                this.files = this.files.filter((f: Part, n: number) => n !== i)
              } })
            }, (file: Part, i: number) => i + (file.filename ?? ''))
          }
        }.width('100%').align(Alignment.Start).scrollable(ScrollDirection.Horizontal)
      }
      TextArea({ text: this.draft, placeholder: this.pane ? '给 Agent 发消息' : '给 Alma 发消息' })
        .width('100%').fontSize(17).fontColor(ink).placeholderColor(muted).backgroundColor(Color.Transparent)
        .maxLines(6).padding(10).onChange(value => this.draft = value)
      Row() {
        if (!this.pane) {
          Button() { Image($r('app.media.ic_plus')).width(23).height(23) }
            .width(48).height(48).padding(0).backgroundColor(Color.Transparent)
            .accessibilityText('添加附件').id('composer.attach').bindMenu(this.attachmentMenu())
          Row({ space: 6 }) {
            Image($r('app.media.ic_model')).height(15).width(15)
            Text(this.modelTitle()).fontSize(14).fontColor(ink)
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).flexShrink(1)
            Image($r('app.media.ic_down')).height(13).width(13)
          }.height(48).layoutWeight(1).padding({ left: 6, right: 6 }).onClick(() => this.showModels())
        } else {
          Blank()
        }
        Button() {
          Image(this.generating ? $r('app.media.ic_stop') : $r('app.media.ic_send')).width(23).height(23)
        }.width(36).height(36).padding(0).margin(6).responseRegion({ x: -6, y: -6, width: 48, height: 48 })
          .backgroundColor(ink).accessibilityText(this.generating ? '停止' : '发送')
          .enabled(!this.busy && (this.generating || !!this.draft.trim() || this.files.length > 0)).onClick(() => this.send())
      }.width('100%')
    }.backgroundColor(glass).padding(8).borderRadius(25).margin({ bottom: 10 })
  }

  private present(sheet: string): void {
    if (sheet === '设置') this.refreshSettings()
    this.sheet = sheet
    this.showSheet = true
  }

  @Builder
  sheetContent() {
    if (this.sheet === '设置' && this.device) {
      Settings({ device: this.device, logs: this.logs, phone: $phone, desktop: $desktop,
        ready: this.settingsReady, loading: this.loadingSettings, models: this.models, favorites: this.favorites,
        close: () => this.showSheet = false, forget: () => this.confirmForget(),
        reload: () => this.refreshSettings(), update: (next: DesktopPrefs) => this.saveDesktop(next) })
    } else if (this.sheet === '模型' && this.current) {
      ModelPicker({ thread: this.current, models: this.models, favorites: this.favorites, defaultId: this.defaultId,
        save: (patch: ModelChange) => this.saveModel(patch), close: () => this.showSheet = false })
    } else if (this.sheet === '文件') {
      Files({ api: this.client, space: this.current?.workspaceId ?? '', pane: this.pane })
    } else {
      AgentControls({ api: this.client, terminalSize: this.phone.terminal, pane: this.pane, spaces: this.fleet.workspaces, workspace: this.space,
        opened: (p: Pane) => {
          this.showSheet = false
          this.openPane(p)
        } })
    }
  }

  @Builder
  chatMenu() {
    Menu() {
      MenuItem({ content: '刷新' }).onClick(() => {
        this.error = ''
        this.loadMessages()
      })
      if (this.pane || this.current?.workspaceId) {
        MenuItem({ content: '文件' }).onClick(() => this.present('文件'))
      }
      if (this.pane) {
        MenuItem({ content: '终端' }).onClick(() => this.present('终端'))
      } else {
        MenuItem({ content: '模型' }).onClick(() => this.showModels())
      }
      MenuItem({ content: '设置' }).onClick(() => this.present('设置'))
    }
  }

  build() {
    Column() {
      if (this.error) { Text(this.error).fontColor($r('app.color.error')).padding(8) }
      if (!this.online && !this.threads.length) {
        this.pairing()
      } else if (!this.online) {
        Column() { this.sidebar() }.width('100%').height('100%').enabled(false)
      } else if (this.current) {
        this.chat()
      } else if (this.section === '个人助手') {
        this.assistant()
      } else {
        this.sidebar()
      }
    }.width('100%').height('100%').padding({ left: this.online ? 16 : 24, right: this.online ? 16 : 24 })
      .bindSheet($$this.showSheet, this.sheetContent(), {
        height: SheetSize.LARGE, backgroundColor: bg, showClose: this.sheet !== '模型' && this.sheet !== '设置',
        dragBar: this.sheet !== '设置',
        keyboardAvoidMode: (this.sheet === '模型' || this.sheet === '设置') && deviceInfo.sdkApiVersion >= 13 ?
          SheetKeyboardAvoidMode.RESIZE_ONLY : undefined
      })
      .backgroundColor(this.online ? bg : $r('sys.color.ohos_id_color_background'))
  }
}
