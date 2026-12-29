import { util } from '@kit.ArkTS'
import { Backend } from './Backend'
import { AgentSpace, Pane, Prompt, parsePrompt, promptKeys } from './Protocol'
import { ink, bg, muted, glass, panel } from './Transcript'

interface Installed { installed: string[] }
interface RpcParams {
  pane_id?: string
  workspace_id?: string
  name?: string
  kind?: string
  focus?: boolean
  source?: string
  format?: string
  keys?: string[]
}
interface Screen { text: string }
interface RpcResult { pane_id?: string; pane?: RpcResult; panes?: RpcResult[]; tab?: RpcResult; read?: Screen }
interface RpcError { message?: string }
interface RpcReply { result?: RpcResult; error?: RpcError }

async function rpc(api: Backend, method: string, params: RpcParams): Promise<RpcResult> {
    const reply = JSON.parse(await api.request('/api/herdr/rpc', JSON.stringify({ method, params }))) as RpcReply
    if (reply.error) throw Error(reply.error.message?.includes('not an available shell') ? 'waiting' : 'rpc')
    return reply.result ?? {}
  }

@Component
export struct AgentControls {
  terminalSize: number = 13
  api?: Backend
  pane: string = ''
  spaces: AgentSpace[] = []
  @State workspace: string = ''
  opened: (p: Pane) => void = () => {}
  @State agents: string[] = []
  @State screen: string = ''
  @State error: string = ''
  @State busy: boolean = false
  private active: boolean = true

  aboutToAppear(): void {
    if (this.pane) this.read()
    else this.installed()
  }

  aboutToDisappear(): void {
    this.active = false
  }

  private async installed(): Promise<void> {
    this.busy = true
    try {
      this.agents = (JSON.parse(await this.api!.request('/api/herdr/agents')) as Installed).installed ?? []
    } catch {
      this.error = '无法获取已安装的 Agent'
    } finally {
      this.busy = false
    }
  }

  private async launch(kind: string): Promise<void> {
    if (this.busy || !this.workspace) return
    this.busy = true
    this.error = ''
    try {
      const created = await rpc(this.api!, 'tab.create', { workspace_id: this.workspace, focus: false })
      const id = created.pane_id || created.pane?.pane_id || created.panes?.[0]?.pane_id || created.tab?.panes?.[0]?.pane_id
      if (!id) throw Error('pane')
      const name = kind + '-' + util.generateRandomUUID().slice(0, 8)
      for (let attempt = 0; attempt < 60 && this.active; attempt++) {
        try {
          await rpc(this.api!, 'agent.start', { name, kind, pane_id: id })
          break
        } catch (err) {
          if ((err as Error).message !== 'waiting' || attempt === 59) throw Error('start')
          await new Promise<void>(resolve => setTimeout(resolve, 500))
        }
      }
      if (this.active) this.opened({ pane_id: id, workspace_id: this.workspace, tab_id: '', agent: kind, agent_status: 'idle' })
    } catch {
      this.error = '启动未确认，请先检查电脑上的标签页'
    } finally {
      this.busy = false
    }
  }

  private async read(key?: string): Promise<void> {
    if (this.busy || !this.pane) return
    this.busy = true
    this.error = ''
    try {
      if (key) {
        await rpc(this.api!, 'pane.send_keys', { pane_id: this.pane, keys: [key] })
        await new Promise<void>(resolve => setTimeout(resolve, 250))
      }
      const result = await rpc(this.api!, 'pane.read', { pane_id: this.pane, source: 'visible', format: 'text' })
      this.screen = result.read?.text ?? ''
    } catch {
      this.error = '终端状态未知，请刷新'
      this.screen = ''
    } finally {
      this.busy = false
    }
  }

  build() {
    Column({ space: 12 }) {
      Text(this.pane ? '终端' : '新建 Agent').fontSize(19).fontWeight(FontWeight.Bold).fontColor(ink)
      if (this.error) { Text(this.error).fontColor($r('app.color.error')) }
      if (this.busy) { LoadingProgress().color(ink).width(24).height(24) }
      if (this.pane) {
        Scroll() {
          Text(this.screen).fontFamily('monospace').fontSize(this.terminalSize).fontColor(ink)
            .copyOption(CopyOptions.LocalDevice).width('100%')
        }.layoutWeight(1).align(Alignment.TopStart)
        Row({ space: 5 }) {
          ForEach(['esc', 'up', 'down', 'enter'], (key: string, i: number) => {
            Button(['Esc', '↑', '↓', '确认'][i]).fontColor(ink).backgroundColor(glass).layoutWeight(1).padding(0)
              .enabled(!this.busy && !!this.screen).onClick(() => this.read(key))
          })
          Button('刷新').fontColor(ink).backgroundColor(panel).onClick(() => this.read())
        }.width('100%')
      } else {
        Text('项目').fontColor(muted)
        Scroll() {
          Row({ space: 8 }) {
            ForEach(this.spaces, (w: AgentSpace) => {
              Button(w.label).backgroundColor(this.workspace === w.workspace_id ? ink : glass)
                .fontColor(this.workspace === w.workspace_id ? bg : ink).enabled(!this.busy)
                .onClick(() => this.workspace = w.workspace_id)
            })
          }
        }.scrollable(ScrollDirection.Horizontal).width('100%').align(Alignment.Start)
        if (!this.agents.length && !this.busy) { Text('暂无可用 Agent').fontColor(muted) }
        List({ space: 8 }) {
          ForEach(this.agents, (kind: string) => {
            ListItem() {
              Button(kind).width('100%').height(48).fontColor(ink).backgroundColor(panel)
                .enabled(!!this.workspace && !this.busy).onClick(() => this.launch(kind))
            }
          })
        }.height('100%').layoutWeight(1).width('100%')
      }
    }.padding(16).backgroundColor(bg).width('100%').height('100%')
  }
}

@Component
export struct AgentPrompt {
  api?: Backend
  pane: string = ''
  terminal: () => void = () => {}
  @State screen: string = ''
  @State prompt?: Prompt = undefined
  @State busy: boolean = false
  @State error: string = ''
  private active: boolean = true

  aboutToAppear(): void {
    this.check()
  }

  aboutToDisappear(): void {
    this.active = false
  }

  private async check(index: number = -1): Promise<void> {
    if (!this.api || this.busy) return
    this.busy = true
    this.error = ''
    try {
      const params: RpcParams = { pane_id: this.pane, source: 'visible', format: 'text' }
      const latest = (await rpc(this.api, 'pane.read', params)).read?.text ?? ''
      if (!this.active) return
      if (index >= 0) {
        const keys = promptKeys(this.screen, latest, index)
        if (keys.length) {
          this.prompt = undefined
          await rpc(this.api, 'pane.send_keys', { pane_id: this.pane, keys })
          return
        }
        this.error = '内容已变化，请重新选择'
      }
      this.screen = latest
      this.prompt = parsePrompt(latest)
    } catch {
      this.error = '请在终端核对当前状态'
    } finally {
      this.busy = false
    }
  }

  build() {
    Scroll() {
      Column({ space: 7 }) {
        Row() {
          Text(this.prompt?.question || '需要输入').fontColor(ink).fontWeight(FontWeight.Medium).layoutWeight(1)
          Button('终端').fontSize(13).fontColor(ink).backgroundColor(panel).onClick(() => this.terminal())
        }.width('100%')
        if (this.error) { Text(this.error).fontColor($r('app.color.error')) }
        if (this.prompt) {
          ForEach(this.prompt.options, (s: string, i: number) => {
            Text(String(i + 1) + '   ' + s).fontColor(ink).fontSize(15).width('100%').padding(12)
              .backgroundColor(this.prompt?.cursor === i ? $r('app.color.selected') : $r('app.color.option')).borderRadius(14)
              .enabled(!this.busy).onClick(() => this.check(i))
          }, (s: string, i: number) => i + s)
        }
      }.width('100%').padding(14)
    }.constraintSize({ maxHeight: '38%' }).backgroundColor(glass).borderRadius(23).margin({ bottom: 8 })
  }
}
