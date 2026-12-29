import { bundleManager, common } from '@kit.AbilityKit'
import { deviceInfo } from '@kit.BasicServicesKit'
import { ink, bg, glass, muted, line } from './Transcript'
import { ConnectionInfo, DesktopPrefs, PhonePrefs, Model, ModelGroup, ModelRow, modelGroups, modelKey, modelName,
  clock, dateKey } from './Protocol'
import { savePrefs } from './Preferences'

const card = $r('app.color.card')
const accent = $r('app.color.accent')
const red = $r('app.color.error')
const toolModes = ['auto', 'always', 'never']
const toolLabels = ['自动', '展开', '折叠']
const themes = ['system', 'light', 'dark']
const launches = ['个人助手', '对话', 'Agent']

@Component
export struct Settings {
  @Prop device: ConnectionInfo
  logs: string[] = []
  @Link phone: PhonePrefs
  @Link desktop: DesktopPrefs
  @Prop ready: boolean
  @Prop loading: boolean
  @Prop models: Model[]
  @Prop favorites: string[]
  close: () => void = () => {}
  forget: () => void = () => {}
  reload: () => void = () => {}
  update: (next: DesktopPrefs) => Promise<void> = async () => {}
  @State private page: string = '设置'
  @State private query: string = ''
  @State private saving: boolean = false
  @State private error: string = ''
  private version: string = ''

  aboutToAppear(): void {
    try {
      this.version = bundleManager.getBundleInfoForSelfSync(bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT).versionName
    } catch {
      this.version = '—'
    }
  }

  private async local(key: string, index: number): Promise<void> {
    if (this.saving) return
    const next: PhonePrefs = {
      appearance: key === 'theme' ? themes[index] : this.phone.appearance,
      launch: key === 'launch' ? launches[index] : this.phone.launch,
      textSize: key === 'size' ? 15 + index * 2 : this.phone.textSize,
      terminal: key === 'terminal' ? index : this.phone.terminal
    }
    this.error = ''
    this.saving = true
    try {
      await savePrefs(this.getUIContext().getHostContext() as common.UIAbilityContext, this.phone, next)
      this.phone = next
    } catch {
      this.error = '无法保存手机设置'
    } finally {
      this.saving = false
    }
  }

  private async sync(tools: string, fold: boolean, model: string): Promise<void> {
    if (!this.ready || this.saving || this.loading) return
    this.saving = true
    this.error = ''
    try {
      await this.update({ tools, fold, toolModel: model })
      this.page = '设置'
    } catch {
      this.error = '无法保存，请检查连接后重试'
    } finally {
      this.saving = false
    }
  }

  private label(): string {
    const id = this.desktop.toolModel
    const m = this.models.find((item: Model) => modelKey(item) === id)
    return m ? modelName(m).split(' · ')[0] : id.split(':').pop() || '自动'
  }

  @Builder
  heading(title: string) {
    Text(title).fontColor(muted).fontSize(15).fontWeight(FontWeight.Medium)
      .padding({ left: 16, top: 9, bottom: 10 }).width('100%')
  }

  @Builder
  field(title: string, value: string) {
    Row({ space: 16 }) {
      Text(title).fontColor(ink).fontSize(17)
      Text(value).fontColor(muted).fontSize(16).layoutWeight(1).textAlign(TextAlign.End)
        .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
    }.width('100%').constraintSize({ minHeight: 52 }).padding({ top: 8, bottom: 8 })
  }

  @Builder
  link(title: string, value: string) {
    Row({ space: 8 }) {
      Text(title).fontColor(ink).fontSize(17)
      Text(value).fontColor(muted).fontSize(16).layoutWeight(1).maxLines(1)
        .textAlign(TextAlign.End).textOverflow({ overflow: TextOverflow.Ellipsis })
      Image($r('app.media.ic_down')).width(14).height(14).rotate({ angle: -90 })
    }.width('100%').constraintSize({ minHeight: 52 }).onClick(() => {
      this.query = ''
      this.error = ''
      this.page = title
    })
  }

  private selected(key: string, index: number): boolean {
    if (key === 'theme') return themes[index] === this.phone.appearance
    if (key === 'launch') return launches[index] === this.phone.launch
    return this.phone.textSize === 15 + index * 2
  }

  @Builder
  segments(key: string, names: string[]) {
    Row() {
      ForEach(names, (label: string, i: number) => {
        Button(label).fontSize(14).fontColor(ink).fontWeight(this.selected(key, i) ? FontWeight.Medium : FontWeight.Normal)
          .layoutWeight(1).padding(0).height(34).borderRadius(14)
          .backgroundColor(this.selected(key, i) ? $r('app.color.choice') : Color.Transparent)
          .responseRegion({ x: 0, y: -7, width: '100%', height: 48 })
          .id('settings.' + key + '.' + i).accessibilityText(label + (this.selected(key, i) ? '，已选择' : ''))
          .onClick(() => this.local(key, i))
      }, (label: string) => label)
    }.width('100%').padding(3).borderRadius(17).backgroundColor(glass).margin({ top: 11, bottom: 11 })
  }

  @Builder
  deviceRows() {
    this.heading('你的设备')
    Row({ space: 12 }) {
      Image($r('app.media.ic_monitor')).width(22).height(22)
      Column({ space: 4 }) {
        Text(this.device.name).fontSize(17).fontColor(ink).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        Row({ space: 5 }) {
          Row().width(7).height(7).borderRadius(4).backgroundColor(accent)
          Text(this.device.status).fontSize(13).fontColor(accent)
        }
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      Image($r('app.media.ic_check')).width(17).height(17)
    }.width('100%').padding(16).backgroundColor(card).borderRadius(26).margin({ bottom: 18 })
    this.heading('连接')
    Column() {
      this.field('主机', this.device.host)
      Divider().color(line)
      this.field('加密', this.device.encryption)
      if (this.device.pairedAt) {
        Divider().color(line)
        this.field('配对时间', dateKey(new Date(this.device.pairedAt)) + ' ' + clock(this.device.pairedAt))
      }
      Divider().color(line)
      Text('忘记此设备').fontSize(17).fontColor(red).width('100%').height(52)
        .id('settings.forget').onClick(this.forget)
    }.padding({ left: 16, right: 16 }).backgroundColor(card).borderRadius(26).margin({ bottom: 18 })
  }

  @Builder
  toolMenu() {
    Menu() {
      ForEach(toolLabels, (label: string, i: number) => {
        MenuItem({ content: label }).selected(this.desktop.tools === toolModes[i])
          .onClick(() => this.sync(toolModes[i], this.desktop.fold, this.desktop.toolModel))
      })
    }
  }

  @Builder
  chatRows() {
    this.heading('对话')
    Column() {
      if (this.loading) {
        LoadingProgress().width(26).height(52).color(muted)
      } else if (this.ready) {
        Row({ space: 8 }) {
          Text('工具调用').fontSize(17).fontColor(ink).layoutWeight(1)
          Text(toolLabels[toolModes.indexOf(this.desktop.tools)]).fontSize(16).fontColor(muted)
          Image($r('app.media.ic_down')).width(14).height(14)
        }.width('100%').height(52).id('settings.tools').bindMenu(this.toolMenu())
        Divider().color(line)
        Row() {
          Text('折叠思考').fontSize(17).fontColor(ink).layoutWeight(1)
          Toggle({ type: ToggleType.Switch, isOn: this.desktop.fold }).selectedColor(accent)
            .responseRegion({ x: -6, y: -14, width: 48, height: 48 }).id('settings.fold').accessibilityText('折叠思考').onChange((on: boolean) => {
              if (on !== this.desktop.fold) this.sync(this.desktop.tools, on, this.desktop.toolModel)
            })
        }.height(52).width('100%')
        Divider().color(line)
        this.link('工具模型', this.label())
      } else {
        Text('设置加载失败，点击重试').height(52).fontColor(red).onClick(this.reload)
      }
    }.width('100%').padding({ left: 16, right: 16 }).backgroundColor(card).borderRadius(26)
    Text('与电脑同步').fontSize(13).fontColor(muted).width('100%').padding({ left: 16, top: 8, bottom: 18 })
  }

  @Builder
  root() {
    Scroll() {
      Column() {
        this.deviceRows()
        Column() {
          Text('启动时打开').fontSize(17).width('100%').fontColor(ink)
          this.segments('launch', ['Alma', '对话', 'Agent'])
        }.padding({ left: 16, right: 16, top: 14 }).backgroundColor(card).borderRadius(26).margin({ bottom: 18 })
        this.chatRows()
        this.heading('外观')
        Column() {
          this.segments('theme', ['跟随系统', '浅色', '深色'])
          if (deviceInfo.sdkApiVersion >= 13) {
            Divider().color(line)
            Text('文字大小').width('100%').fontSize(17).fontColor(ink).margin({ top: 14 })
            this.segments('size', ['小', '标准', '大', '特大'])
          }
        }.padding({ left: 16, right: 16 }).backgroundColor(card).borderRadius(26).margin({ bottom: 18 })
        this.heading('终端')
        Row({ space: 8 }) {
          Text('文字大小').fontSize(17).fontColor(ink).layoutWeight(1)
          Text(this.phone.terminal + ' pt').fontSize(16).fontColor(muted)
          Row() {
            ForEach([-1, 1], (step: number) => {
              Button() {
                Image(step < 0 ? $r('app.media.ic_minus') : $r('app.media.ic_plus')).width(17).height(17)
              }.backgroundColor(Color.Transparent).width(48).height(36).padding(0)
                .responseRegion({ x: 0, y: -6, width: 48, height: 48 }).accessibilityText(step < 0 ? '减小字号' : '增大字号')
                .enabled(step < 0 ? this.phone.terminal > 8 : this.phone.terminal < 24)
                .id('settings.terminal.' + step).onClick(() => this.local('terminal', this.phone.terminal + step))
            })
          }.backgroundColor(glass).borderRadius(14)
        }.width('100%').padding({ left: 16, right: 16 }).height(56).backgroundColor(card).borderRadius(26).margin({ bottom: 18 })
        this.heading('关于')
        Column() {
          this.field('版本', this.version)
          Divider().color(line)
          this.link('连接日志', '')
        }.padding({ left: 16, right: 16 }).backgroundColor(card).borderRadius(26)
      }.width('100%').padding({ left: 16, right: 16, top: 6, bottom: 36 })
    }.layoutWeight(1).width('100%').id('settings.root').scrollBar(BarState.Off)
  }

  @Builder
  modelRow(title: string, detail: string, value: string) {
    Row({ space: 8 }) {
      Column({ space: 2 }) {
        Text(title).fontSize(17).fontColor(ink).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
        if (detail) { Text(detail).fontSize(13).fontColor(muted).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }) }
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      if (value === this.desktop.toolModel) {
        Image($r('app.media.ic_check')).width(18).height(18)
      }
    }.width('100%').constraintSize({ minHeight: 52 }).padding({ top: 8, bottom: 8, left: 16, right: 16 })
      .onClick(() => this.sync(this.desktop.tools, this.desktop.fold, value))
  }

  @Builder
  picker(offered: Model[]) {
    List() {
      if (!this.query.trim()) {
        ListItem() {
          Column() {
            this.modelRow('自动', '', '')
            if (this.desktop.toolModel && !offered.some((m: Model) => modelKey(m) === this.desktop.toolModel)) {
              this.modelRow(this.label(), '', this.desktop.toolModel)
            }
          }.backgroundColor(card).borderRadius(26)
        }
        if (!offered.length && this.models.length) {
          ListItem() {
            Text('ACP Agent 无法执行后台任务。请添加 API 提供商后再选择工具模型。').fontColor(muted).fontSize(13).padding(16)
          }
        }
      }
      ForEach(modelGroups(offered, this.favorites, '', this.query), (group: ModelGroup) => {
        ListItem() {
          Column() {
            this.heading(group.title)
            Column() {
              ForEach(group.rows, (item: ModelRow) => {
                this.modelRow(item.title, item.detail, modelKey(item.model))
              })
            }.backgroundColor(card).borderRadius(26)
          }.margin({ top: 12 })
        }
      })
      if (this.query.trim() && !modelGroups(offered, this.favorites, '', this.query).length) {
        ListItem() { Text('没有结果').fontSize(15).fontColor(muted).padding(24) }
      }
    }.height('100%').width('100%').layoutWeight(1).padding(16).id('settings.models')
    Search({ value: this.query, placeholder: '搜索模型' }).fontColor(ink).backgroundColor(glass)
      .placeholderColor(muted).searchIcon({ color: ink }).height(48).margin({ left: 28, right: 28, bottom: 28 })
      .onChange(value => this.query = value)
  }

  build() {
    Column() {
      Stack() {
        Text(this.page).fontWeight(FontWeight.Medium).fontSize(18).fontColor(ink)
        Row() {
          if (this.page !== '设置') {
            Button() { Image($r('app.media.ic_back')).width(22).height(22) }
              .width(48).height(48).padding(0).backgroundColor(glass).accessibilityText('返回')
              .id('settings.back').onClick(() => this.page = '设置')
          }
          Blank()
          if (this.saving) { LoadingProgress().width(28).height(28).color(muted) }
          else {
            Button('完成').height(48).fontSize(16).fontColor(ink).backgroundColor(Color.Transparent)
              .id('settings.done').onClick(this.close)
          }
        }.width('100%')
      }.width('100%').height(54).padding({ left: 12, right: 12 })
      if (this.error) { Text(this.error).fontColor(red).fontSize(14).padding(8) }
      if (this.page === '设置') {
        this.root()
      } else if (this.page === '工具模型') {
        this.picker(this.models.filter((m: Model) => m.providerType !== 'acp'))
      } else {
        Scroll() {
          Text(this.logs.join('\n')).fontSize(14).lineHeight('24fp').fontFamily('monospace').fontColor(ink)
            .width('100%').copyOption(CopyOptions.LocalDevice).padding(16)
        }.layoutWeight(1).width('100%').align(Alignment.TopStart).id('settings.log')
      }
    }.width('100%').height('100%').backgroundColor(bg).enabled(!this.saving).id('settings.sheet')
  }
}
