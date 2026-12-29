import { Backend } from './Backend'
import { ink, muted, glass, panel } from './Transcript'

interface Choice { label: string; description?: string }
interface Question {
  question: string
  header?: string
  multiSelect?: boolean
  allowCustomAnswer?: boolean
  isSecret?: boolean
  options?: Choice[]
}
interface Detail { command?: string; description?: string }
interface Request {
  requestId: string
  threadId: string
  title?: string
  message?: string
  type?: string
  metadata?: Detail
  questions?: Question[]
}
interface Answer { selected: string[]; custom?: string }
interface Decision { action: string; answers?: Answer[] }
interface Reply { requestId: string; response: Decision }

@Component
struct DecisionCard {
  api?: Backend
  request: Request = { requestId: '', threadId: '' }
  reload: () => void = () => {}
  @State index: number = 0
  @State answers: Answer[] = []
  @State sending: boolean = false
  @State error: string = ''

  aboutToAppear(): void {
    this.answers = (this.request.questions ?? []).map((): Answer => ({ selected: [] }))
  }

  private choose(option: string, multi: boolean): void {
    const old = this.answers[this.index].selected
    const selected = old.includes(option) ? old.filter((s: string) => s !== option) : multi ? old.concat(option) : [option]
    this.answers[this.index] = { selected }
  }

  private async reply(action: string): Promise<void> {
    if (this.sending) return
    this.sending = true
    const response: Decision = { action, answers: action === 'accept' ? this.answers : undefined }
    const body: Reply = { requestId: this.request.requestId, response }
    try {
      await this.api!.request('/api/handoff/' + (this.request.questions ? 'user-questions' : 'tool-approvals'), JSON.stringify(body))
      this.reload()
    } catch {
      this.error = '提交失败，请刷新后重试'
      this.sending = false
      this.reload()
    }
  }

  @Builder
  question() {
    Text(this.request.questions![this.index].question).fontWeight(FontWeight.Medium).fontColor(ink).fontSize(16)
    ForEach(this.request.questions![this.index].options ?? [], (option: Choice, i: number) => {
      Text(String(i + 1) + '   ' + option.label + (option.description ? '\n' + option.description : ''))
        .fontSize(15).fontColor(ink).width('100%').padding(11).borderRadius(14)
        .backgroundColor(this.answers[this.index]?.selected.includes(option.label) ? $r('app.color.selected') : $r('app.color.option'))
        .onClick(() => this.choose(option.label, !!this.request.questions![this.index].multiSelect))
    }, (option: Choice) => this.index + option.label)
    if (this.request.questions![this.index].allowCustomAnswer !== false) {
      TextInput({ text: this.answers[this.index]?.custom ?? '', placeholder: '输入回答' }).fontColor(ink)
        .type(this.request.questions![this.index].isSecret ? InputType.Password : InputType.Normal).backgroundColor(panel)
        .onChange(value => { this.answers[this.index] = { selected: [], custom: value } })
    }
  }

  build() {
    Scroll() {
      Column({ space: 8 }) {
        if (this.request.questions?.length) {
          Row() {
            ForEach(this.request.questions, (q: Question, i: number) => {
              Text(q.header || String(i + 1)).fontColor(i === this.index ? ink : muted).padding(8)
                .onClick(() => this.index = i)
            })
          }
          this.question()
          Row() {
            Button('拒绝').fontColor(ink).backgroundColor(panel).onClick(() => this.reply('decline'))
            Blank()
            Button('提交').backgroundColor(ink).fontColor(panel)
              .enabled(this.answers.every((a: Answer) => a.selected.length > 0 || !!a.custom?.trim()))
              .onClick(() => this.reply('accept'))
          }.width('100%')
        } else {
          Text(this.request.title || '需要批准').fontWeight(FontWeight.Bold)
            .fontColor(this.request.type === 'danger' ? $r('app.color.error') : ink)
          Text([this.request.metadata?.description, this.request.metadata?.command, this.request.message]
            .filter((s?: string) => !!s).join('\n')).fontColor(ink).copyOption(CopyOptions.LocalDevice)
          Row() {
            Button('拒绝').fontColor(ink).backgroundColor(panel).onClick(() => this.reply('deny'))
            Blank()
            Button('允许一次').backgroundColor(ink).fontColor(panel).onClick(() => this.reply('allow_once'))
          }.width('100%')
        }
        if (this.error) { Text(this.error).fontColor($r('app.color.error')) }
      }.alignItems(HorizontalAlign.Start).padding(14).width('100%').enabled(!this.sending)
    }.constraintSize({ maxHeight: '42%' }).backgroundColor(glass).borderRadius(22).margin({ bottom: 8 })
  }
}

@Component
export struct Handoff {
  api?: Backend
  thread: string = ''
  @State pending: Request[] = []
  @State failed: boolean = false
  private stops: (() => void)[] = []
  private version: number = 0
  private types: string[] = ['user-questions', 'tool-approvals']

  aboutToAppear(): void {
    this.stops = this.types.map((type: string) => this.api!.listen('/ws/handoff/' + type, () => this.refresh()))
    this.refresh()
  }

  aboutToDisappear(): void {
    this.version++
    this.stops.forEach((stop: () => void) => stop())
  }

  private async refresh(): Promise<void> {
    const version = ++this.version
    try {
      const results = await Promise.all(this.types.map((type: string) => this.api!.request('/api/handoff/' + type)))
      if (version !== this.version) return
      const all: Request[] = []
      for (const result of results) {
        const requests = JSON.parse(result) as Request[]
        for (const r of requests ?? []) {
          if (r.threadId === this.thread && r.requestId && (!r.questions || r.questions.length)) all.push(r)
        }
      }
      this.pending = all.slice(0, 1)
      this.failed = false
    } catch {
      if (version === this.version) this.failed = true
    }
  }

  build() {
    Column() {
      if (this.failed) {
        Text('请求加载失败，点按重试').fontColor(muted).onClick(() => this.refresh())
      }
      ForEach(this.pending, (r: Request) => {
        DecisionCard({ api: this.api, request: r, reload: () => this.refresh() })
      }, (r: Request) => r.requestId)
    }.width('100%')
  }
}
