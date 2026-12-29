import { pasteboard } from '@kit.BasicServicesKit'
import { common } from '@kit.AbilityKit'
import { window } from '@kit.ArkUI'
import { Backend } from './Backend'
import { SaveFile } from './Attachments'
import { replyFiles, DesktopPrefs, expandTools, desktopPrefs, Message, Part, Block, Run, MarkdownTail, markdown, clock, inlineImage, attachmentDetail, messageGroups, MessageGroup, ToolLabel, toolLabel, ToolSection, toolSections, inlineRuns, codeRuns, tableColumns, tableTsv, blockGap } from './Protocol'

export const ink = $r('app.color.ink')
export const muted = $r('app.color.muted')
export const panel = $r('app.color.panel')
export const glass = $r('app.color.glass')
export const bg = $r('app.color.window_background')
export const line = $r('app.color.line')

export function visible(m: Message): boolean {
  return replyFiles(m).length > 0 || (m.message?.parts ?? []).some((p: Part) => p.type === 'file' || p.type === 'dynamic-tool' ||
    p.type.startsWith('tool-') || (p.type === 'text' && !!p.text))
}

const syntax: Record<string, Resource> = {
  'keyword': $r('app.color.keyword'), 'literal': $r('app.color.literal'), 'string': $r('app.color.string_value'), 'number': $r('app.color.number_value'),
  'function': $r('app.color.function_name'), 'comment': $r('app.color.comment')
}

@Builder
function inlineText(value: string, size: number) {
  ForEach(inlineRuns(value), (run: Run) => {
    if (run.style === 'bold') {
      Span(run.text).fontWeight(FontWeight.Bold)
    } else if (run.style === 'code') {
      Span(run.text).fontFamily('monospace').fontSize(size - 1).textBackgroundStyle({ color: glass, radius: 4 })
    } else if (run.style === 'italic') {
      Span(run.text).fontStyle(FontStyle.Italic)
    } else if (run.style === 'strike') {
      Span(run.text).decoration({ type: TextDecorationType.LineThrough })
    } else {
      Span(run.text)
    }
  }, (run: Run, i: number) => i + run.style + run.text)
}

@Component
struct TableGrid {
  full: boolean = false
  rows: string[][] = []
  alignment: string[] = []
  @State widths: number[] = []

  private fit(width: number): void {
    const ui = this.getUIContext()
    const measure = ui.getMeasureUtils()
    const natural = this.rows[0].map(() => Math.round(ui.vp2px(72)))
    this.rows.forEach((row: string[], n: number) => {
      row.forEach((cell: string, i: number) => {
        let px = ui.vp2px(24)
        for (const run of inlineRuns(cell)) {
          px += measure.measureText({ textContent: run.text, fontSize: run.style === 'code' ? 14 : 15,
            fontFamily: run.style === 'code' ? 'monospace' : 'sans-serif',
            fontWeight: run.style === 'bold' || n === 0 ? FontWeight.Bold : FontWeight.Normal })
        }
        natural[i] = Math.max(natural[i], Math.ceil(px))
      })
    })
    this.widths = tableColumns(natural, Math.floor(ui.vp2px(width)), Math.round(ui.vp2px(180)))
  }

  @Builder
  tableRow(cells: string[], header: boolean) {
    Row() {
      ForEach(cells, (cell: string, i: number) => {
        Text() {
          inlineText(cell, 15)
        }.fontSize(15).lineHeight('20fp').fontColor(ink).width((this.widths[i] ?? 0) + 'px')
          .padding({ left: 12, right: 12, top: 8, bottom: 8 })
          .textAlign(this.alignment[i] === 'right' ? TextAlign.End : this.alignment[i] === 'center' ? TextAlign.Center : TextAlign.Start)
          .fontWeight(header ? FontWeight.Medium : FontWeight.Normal).copyOption(CopyOptions.LocalDevice)
      }, (cell: string, i: number) => i + cell)
    }.alignItems(VerticalAlign.Top).border({ width: { top: header ? 0 : 1 }, color: line })
  }

  @Builder
  bodyRows() {
    ForEach(this.rows.slice(1), (cells: string[]) => {
      this.tableRow(cells, false)
    }, (cells: string[], n: number) => n.toString())
  }

  build() {
    Scroll() {
      Column() {
        this.tableRow(this.rows[0], true)
        if (this.full) {
          Scroll() {
            Column() { this.bodyRows() }
          }.layoutWeight(1).align(Alignment.TopStart).scrollBar(BarState.Off)
        } else {
          this.bodyRows()
        }
      }.height(this.full ? '100%' : 'auto')
    }.width('100%').align(Alignment.TopStart).scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off).edgeEffect(EdgeEffect.None)
      .onAreaChange((old: Area, area: Area) => {
        if (area.width !== old.width) this.fit(Number(area.width))
      })
  }
}

async function copyText(ui: UIContext, text: string): Promise<void> {
  try {
    await pasteboard.getSystemPasteboard().setData(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text))
    ui.getPromptAction().showToast({ message: '已复制' })
  } catch {
    ui.getPromptAction().showToast({ message: '复制失败' })
  }
}

function coverInsets(ui: UIContext): Padding {
  const context = ui.getHostContext() as common.UIAbilityContext
  try {
    const main = context.windowStage.getMainWindowSync()
    const bars = main.getWindowAvoidArea(window.AvoidAreaType.TYPE_SYSTEM)
    const nav = main.getWindowAvoidArea(window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR)
    return { top: bars.topRect.height + 'px', bottom: Math.max(bars.bottomRect.height, nav.bottomRect.height) + 'px',
      left: bars.leftRect.width + 'px', right: bars.rightRect.width + 'px' }
  } catch {
    return { top: 48, bottom: 32 }
  }
}

@Component
export struct Attachment {
  @Prop file: Part
  pending: boolean = false
  remove: () => void = () => {}
  @State preview: boolean = false
  @State failed: boolean = false

  @Builder
  photo() {
    Stack({ alignContent: Alignment.TopEnd }) {
      Image(this.file.url).width('100%').height('100%').objectFit(ImageFit.Contain)
        .accessibilityText(this.file.filename || '图片').onClick(() => this.preview = false)
      Button() { Image($r('app.media.ic_close')).width(18).height(18) }
        .width(48).height(48).padding(0).backgroundColor(glass).accessibilityText('关闭')
        .id('attachment.close').onClick(() => this.preview = false).margin(12)
    }.width('100%').height('100%').padding(coverInsets(this.getUIContext())).backgroundColor(Color.Black)
      .id('attachment.preview')
  }

  build() {
    Stack({ alignContent: Alignment.TopEnd }) {
      if (inlineImage(this.file) && !this.failed) {
        Image(this.file.url).width(this.pending ? 64 : 224).height(this.pending ? 64 : 170)
          .borderRadius(10).objectFit(ImageFit.Cover).accessibilityText(this.file.filename || '图片')
          .id('attachment.photo').onClick(() => this.preview = true).onError(() => this.failed = true)
          .bindContentCover($$this.preview, this.photo())
      } else {
        Row({ space: 8 }) {
          Image($r('app.media.ic_file')).width(20).height(20)
          Column({ space: 3 }) {
            Text(this.file.filename || '文件').fontSize(this.pending ? 13 : 15).fontColor(ink)
              .fontWeight(FontWeight.Medium).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
              .ellipsisMode(EllipsisMode.CENTER)
            Text(this.failed ? '图片加载失败' : attachmentDetail(this.file, this.pending)).fontSize(12)
              .fontColor(muted).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          }.alignItems(HorizontalAlign.Start).flexShrink(1)
        }.constraintSize({ maxWidth: this.pending ? 200 : 240, minHeight: this.pending ? 64 : 54 })
          .padding({ left: 10, right: this.pending ? 22 : 10, top: 8, bottom: 8 })
          .backgroundColor(panel).borderRadius(10).id('attachment.file')
      }
      if (this.pending) {
        Button() { Image($r('app.media.ic_close')).width(11).height(11) }
          .width(20).height(20).padding(0).backgroundColor('#CC000000').accessibilityText('移除附件')
          .responseRegion({ x: -22, y: -10, width: 48, height: 48 }).offset({ x: 6, y: -6 })
          .id('attachment.remove').onClick(() => this.remove())
      }
    }.margin(this.pending ? 7 : { bottom: 8 })
  }
}

@Component
struct MarkdownTable {
  block: Block = { kind: 'table', text: '' }
  @State full: boolean = false

  @Builder
  copyMenu() {
    Menu() {
      MenuItem({ content: '复制 Markdown' }).onClick(() => copyText(this.getUIContext(), this.block.text))
      MenuItem({ content: '复制 TSV' }).onClick(() => copyText(this.getUIContext(), tableTsv(this.block.rows!)))
    }
  }

  @Builder
  fullscreen() {
    Column() {
      Row({ space: 8 }) {
        Text('表格').fontSize(16).fontColor(ink).fontWeight(FontWeight.Medium)
        Text(this.block.rows![0].length + ' × ' + this.block.rows!.length).fontSize(13).fontColor(muted)
        Blank()
        Button() { Image($r('app.media.ic_copy')).width(18).height(18) }
          .width(48).height(48).padding(0).backgroundColor(glass).accessibilityText('复制')
          .id('markdown.table.copy').bindMenu(this.copyMenu())
        Button() { Image($r('app.media.ic_close')).width(18).height(18) }
          .width(48).height(48).padding(0).backgroundColor(glass).accessibilityText('关闭')
          .id('markdown.table.close').onClick(() => this.full = false)
      }.width('100%').padding({ left: 16, right: 16, top: 8, bottom: 8 })
      Divider().color(line)
      TableGrid({ rows: this.block.rows!, alignment: this.block.align!, full: true }).layoutWeight(1)
    }.width('100%').height('100%').padding(coverInsets(this.getUIContext())).backgroundColor(bg).id('markdown.table.fullscreen')
  }

  build() {
    Column() {
      Row() {
        Text('表格').fontSize(13).fontColor(muted)
        Blank()
        Button() { Image($r('app.media.ic_expand')).width(16).height(16) }
          .width(48).height(32).padding(0).backgroundColor(Color.Transparent).accessibilityText('全屏查看表格')
          .responseRegion({ x: 0, y: -8, width: 48, height: 48 })
          .id('markdown.table.expand').onClick(() => this.full = true)
      }.width('100%').padding({ left: 10 }).backgroundColor($r('app.color.code_bg'))
      Divider().color(line)
      TableGrid({ rows: this.block.rows!, alignment: this.block.align! })
    }.width('100%').border({ width: 1, color: line, radius: 12 }).clip(true)
      .bindContentCover($$this.full, this.fullscreen())
  }
}

@Component
struct ToolGroup {
  @Prop defaults: DesktopPrefs
  @Prop parts: Part[]
  @State opened: boolean | undefined = undefined
  @State selected: number = 0
  @State showing: boolean = false

  private expanded(): boolean {
    return this.parts.some((p: Part) => p.state === 'approval-requested') ||
      expandTools(this.defaults, this.parts.some((p: Part) => toolLabel(p).status === '运行中'), this.opened)
  }

  @Builder
  detail() {
    if (this.parts[this.selected]) {
      Column() {
        Row() {
          Text(toolLabel(this.parts[this.selected]).title).fontSize(17).fontWeight(FontWeight.Bold)
            .fontColor(ink).maxLines(1).layoutWeight(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          Button('完成').height(48).fontColor(ink).backgroundColor(Color.Transparent)
            .id('tool.done').onClick(() => this.showing = false)
        }.width('100%')
        List({ space: 14 }) {
          ListItem() {
            Text(toolLabel(this.parts[this.selected]).status).fontColor(muted).fontSize(15)
          }
          ForEach(toolSections(this.parts[this.selected]), (s: ToolSection) => {
            ListItem() {
              Column() {
                Row() {
                  Text(s.title).fontColor(muted).fontSize(13)
                  Blank()
                  Button() { Image($r('app.media.ic_copy')).width(17).height(17) }
                    .width(48).height(48).padding(0).backgroundColor(Color.Transparent)
                    .accessibilityText('复制' + s.title).onClick(() => copyText(this.getUIContext(), s.text))
                }.width('100%').padding({ left: 12 })
                Divider().color(line)
                Text(s.text).fontSize(14).fontFamily('monospace').lineHeight('21fp').padding(12)
                  .width('100%').fontColor(s.title === '错误' ? $r('app.color.error') : ink).copyOption(CopyOptions.LocalDevice)
              }.width('100%').backgroundColor(panel).borderRadius(12)
            }
          })
        }.height('100%').width('100%').layoutWeight(1)
      }.padding({ left: 16, right: 16, bottom: 16 }).width('100%').height('100%').id('tool.detail')
    }
  }

  @Builder
  item(label: ToolLabel, i: number) {
    Row({ space: 6 }) {
      if (label.status === '运行中') {
        LoadingProgress().width(14).height(14).color(muted)
      }
      Text(label.title).fontColor(ink).fontSize(15).fontWeight(FontWeight.Medium)
        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).constraintSize({ maxWidth: '48%' })
      Text(label.subject).fontColor(muted).fontSize(15).maxLines(1).layoutWeight(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      if (label.status !== '完成' && label.status !== '运行中') {
        Text(label.status).fontSize(13).fontColor(label.status === '等待批准' ? $r('app.color.warning') : $r('app.color.error'))
      }
      Image($r('app.media.ic_down')).width(12).height(12).rotate({ angle: -90 })
    }.width('100%').constraintSize({ minHeight: 48 }).padding({ left: 12, right: 12 })
      .id('tool.row.' + i).onClick(() => {
        this.selected = i
        this.showing = true
      })
  }

  build() {
    Column() {
      Row({ space: 6 }) {
        Text('使用了 ' + this.parts.length + ' 个工具').fontColor(muted).fontSize(14)
        Image($r('app.media.ic_down')).width(14).height(14).rotate({ angle: this.expanded() ? 180 : 0 })
      }.width('100%').height(48).id('tool.group').onClick(() => this.opened = !this.expanded())
      if (this.expanded()) {
        Column() {
          ForEach(this.parts, (p: Part, i: number) => {
            if (i > 0) { Divider().color(line) }
            this.item(toolLabel(p), i)
          }, (p: Part, i: number) => i + JSON.stringify(toolLabel(p)))
        }.width('100%').backgroundColor(panel).borderRadius(12).margin({ bottom: 8 })
      }
    }.width('100%').bindSheet($$this.showing, this.detail(), {
      detents: [SheetSize.MEDIUM, SheetSize.LARGE], backgroundColor: bg, showClose: false
    })
  }
}

@Component
export struct Transcript {
  api?: Backend
  @Prop defaults: DesktopPrefs = desktopPrefs({})
  @Prop @Watch('refresh') row: Message
  @Prop @Watch('refresh') streaming: boolean = false
  private tail?: MarkdownTail
  @State groups: MessageGroup[] = []

  aboutToAppear(): void {
    this.refresh()
  }

  private refresh(): void {
    if (!this.streaming) this.tail = undefined
    this.groups = messageGroups((this.row.message.parts ?? []).concat(replyFiles(this.row)))
  }

  private parse(group: MessageGroup, last: boolean): Block[] {
    const text = group.parts.map((p: Part) => p.text).join('\n')
    if (!this.streaming || !last) return markdown(text)
    if (!this.tail) this.tail = new MarkdownTail()
    return this.tail.parse(text)
  }

  @Builder
  prose(block: Block, size: number) {
    Text() {
      inlineText(block.text, size)
    }.fontColor(ink).fontSize(size).fontWeight(block.kind === 'title' && (block.level ?? 0) <= 4 ?
      FontWeight.Bold : FontWeight.Normal)
      .lineHeight((block.kind === 'title' ? size * 1.193 : 23.3) + 'fp').copyOption(CopyOptions.LocalDevice)
  }

  @Builder
  rich(block: Block) {
    if (block.kind === 'code') {
      Column() {
        Row() {
          Text(block.language || '').fontSize(13).fontColor(muted).layoutWeight(1).maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Button() { Image($r('app.media.ic_copy')).width(17).height(17) }
            .width(48).height(40).padding(0).backgroundColor(Color.Transparent).accessibilityText('复制')
            .id('markdown.code.copy')
            .responseRegion({ x: 0, y: -4, width: 48, height: 48 }).onClick(() => copyText(this.getUIContext(), block.text))
        }.width('100%').padding({ left: 12 }).border({ width: { bottom: 1 }, color: line })
        Scroll() {
          Text() {
            ForEach(codeRuns(block.text, block.language ?? ''), (run: Run) => {
              Span(run.text).fontColor(syntax[run.style] ?? $r('app.color.code_text'))
            }, (run: Run, i: number) => i + run.style + run.text)
          }.fontFamily('monospace').fontSize(15).lineHeight('22fp')
            .copyOption(CopyOptions.LocalDevice).padding(12)
        }.scrollable(ScrollDirection.Horizontal).width('100%').align(Alignment.Start)
          .scrollBar(BarState.Off).edgeEffect(EdgeEffect.None)
      }.width('100%').backgroundColor($r('app.color.code_bg')).border({ width: 1, color: line, radius: 14 }).clip(true)
    } else if (block.kind === 'table') {
      MarkdownTable({ block })
    } else if (block.kind === 'list') {
      Row() {
        Text(block.marker).fontColor(ink).fontSize(17).lineHeight('23.3fp').textAlign(TextAlign.End)
          .constraintSize({ minWidth: 34 }).padding({ right: 8.5 })
        Column() { this.prose(block, 17) }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      }.alignItems(VerticalAlign.Top).width('100%').padding({ left: Math.min(block.level ?? 0, 5) * 34 })
    } else {
      this.prose(block, block.level === 1 ? 23 : block.level === 2 ? 20.4 : block.level === 3 ? 18 : 17)
    }
  }

  @Builder
  blocks(items: Block[]) {
    ForEach(items, (block: Block, i: number) => {
      Column() {
        this.rich(block)
      }.width('100%').alignItems(HorizontalAlign.Start).margin({ top: blockGap(items[i - 1], block) })
    }, (block: Block, i: number) => i + JSON.stringify(block))
  }

  build() {
    Column() {
      Repeat<MessageGroup>(this.groups).each((item: RepeatItem<MessageGroup>) => {
        if (item.item.kind === 'tool') {
          ToolGroup({ parts: item.item.parts, defaults: this.defaults })
        } else if (item.item.kind === 'file') {
          Row({ space: 8 }) {
            Attachment({ file: item.item.parts[0] }).flexShrink(1)
            SaveFile({ api: this.api, file: item.item.parts[0] })
          }
        } else if (this.row.message.role === 'user') {
          Text(item.item.parts.map((p: Part) => p.text).join('\n')).fontSize(17).fontColor(ink).lineHeight(24)
            .copyOption(CopyOptions.LocalDevice).constraintSize({ maxWidth: '87%' })
            .padding({ left: 15, right: 15, top: 10, bottom: 10 }).backgroundColor($r('app.color.bubble')).borderRadius(22)
        } else {
          this.blocks(this.parse(item.item, item.index === this.groups.length - 1))
        }
      }).key((g: MessageGroup, i: number) => i + g.kind)
      if (this.row.message.role !== 'user' && this.row.createdAt) {
        Text(clock(this.row.createdAt)).fontSize(11).fontColor(muted).margin({ top: 7 })
      }
    }.width('100%').alignItems(this.row.message.role === 'user' ? HorizontalAlign.End : HorizontalAlign.Start)
  }
}
