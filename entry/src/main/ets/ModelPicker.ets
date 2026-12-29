import { Model, Thread, ModelRow, ModelGroup, ModelChange, modelName, modelKey, modelGroups, levels, speeds,
  modelChange, speedChange } from './Protocol'
import { ink, muted, glass, panel } from './Transcript'

const labels: Record<string, string> = {
  'none': '关', 'off': '关', 'minimal': '极低', 'low': '低', 'medium': '中', 'high': '高', 'xhigh': '超高',
  'max': '最高', 'ultra': 'Ultra', 'persistent': '持久'
}

@Component
export struct ModelPicker {
  @Prop @Watch('reload') models: Model[]
  @Prop @Watch('reload') favorites: string[]
  thread: Thread = { id: '', title: '' }
  @Prop @Watch('reload') defaultId: string
  save: (patch: ModelChange) => Promise<void> = async () => {}
  close: () => void = () => {}
  @State private query: string = ''
  @State private groups: ModelGroup[] = []
  @State private selected?: Model = undefined
  @State private detail: boolean = false
  @State private effort: string = 'medium'
  @State private speed: string = '标准'
  @State private saving: boolean = false
  @State private error: string = ''

  aboutToAppear(): void {
    this.selected = this.models.find((m: Model) => modelKey(m) === (this.thread.model || this.defaultId))
    this.effort = this.thread.reasoningEffort || 'medium'
    const fast = this.thread.fastMode ?? (this.selected?.capabilities?.defaultServiceTier === 'priority')
    this.speed = fast ? (this.thread.metadata?.ultrafast ? 'Ultrafast' : 'Fast') : '标准'
    this.filter('')
  }

  private reload(): void {
    const id = this.selected ? modelKey(this.selected) : this.thread.model || this.defaultId
    this.selected = this.models.find((m: Model) => modelKey(m) === id)
    if (!this.selected) this.detail = false
    this.filter(this.query)
  }

  private filter(query: string): void {
    this.query = query
    this.groups = modelGroups(this.models, this.favorites, this.selected ? modelKey(this.selected) : '', query)
  }

  private async update(patch: ModelChange, m?: Model, speed?: string): Promise<void> {
    if (this.saving) return
    this.saving = true
    this.error = ''
    try {
      await this.save(patch)
      if (patch.reasoningEffort) this.effort = patch.reasoningEffort
      if (speed) this.speed = speed
      if (m) {
        this.selected = m
        if (this.thread.fastMode === undefined) {
          this.speed = m.capabilities?.defaultServiceTier === 'priority' ? 'Fast' : '标准'
        }
        this.filter(this.query)
        if (m.capabilities?.reasoning) this.detail = true
        else this.close()
      }
    } catch {
      this.error = '模型设置保存失败'
    } finally {
      this.saving = false
    }
  }

  private pick(m: Model): void {
    if (this.selected && modelKey(this.selected) === modelKey(m)) {
      if (m.capabilities?.reasoning) this.detail = true
      return
    }
    this.update(modelChange(m, this.effort), m)
  }

  @Builder
  speedRow(options: string[]) {
    if (options.length === 2) {
      Row() {
        Text('Fast').fontColor(ink).fontSize(17)
        Blank()
        Toggle({ type: ToggleType.Switch, isOn: this.speed !== '标准' }).selectedColor($r('app.color.accent')).onChange((on: boolean) => {
          const next = on ? 'Fast' : '标准'
          this.update(speedChange(next), undefined, next)
        })
      }.height(48).width('100%').padding({ left: 14, right: 14 })
    } else if (options.length === 3) {
      Column({ space: 8 }) {
        Text('速度').fontColor(ink).fontSize(17)
        Row() {
          ForEach(options, (option: string) => {
            Button(option).height(48).layoutWeight(1).fontSize(14).fontColor(ink)
              .backgroundColor(this.speed === option ? glass : Color.Transparent)
              .onClick(() => {
                if (option !== this.speed) this.update(speedChange(option), undefined, option)
              })
          })
        }.width('100%').backgroundColor(panel).borderRadius(24)
      }.alignItems(HorizontalAlign.Start).padding(14)
    }
  }

  @Builder
  effortPage(options: string[]) {
    Column({ space: 20 }) {
      Column() {
        Text('推荐').fontSize(13).fontColor(muted).opacity(this.effort === 'medium' ? 1 : 0)
        Text(labels[this.effort] || this.effort).fontSize(20).fontWeight(FontWeight.Bold).fontColor(ink)
      }
      Slider({ value: Math.max(0, options.indexOf(this.effort)), min: 0, max: Math.max(1, options.length - 1), step: 1 })
        .showSteps(true).trackColor(glass).selectedColor(ink).blockColor(ink).width('100%').height(48)
        .enabled(options.length > 1).id('model.effort').accessibilityText('思考强度')
        .onChange((value: number, mode: SliderChangeMode) => {
          if ((mode === SliderChangeMode.End || mode === SliderChangeMode.Click) && options[value] !== this.effort) {
            this.update({ reasoningEffort: options[value], skipUpdatedAt: true })
          }
        })
      Text('级别越高，回答前想得越久，难题答得更好，但更慢，也更耗用量。')
        .fontColor(muted).fontSize(13).textAlign(TextAlign.Center)
      this.speedRow(speeds(this.selected))
    }.width('100%').padding(24)
  }

  @Builder
  row(item: ModelRow) {
    Row({ space: 8 }) {
      Column({ space: 2 }) {
        Text(item.title).maxLines(2).fontColor(ink).fontSize(17).textOverflow({ overflow: TextOverflow.Ellipsis })
          .fontWeight(item.active ? FontWeight.Medium : FontWeight.Normal)
        if (item.detail) {
          Text(item.detail).fontColor(muted).fontSize(13).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            .ellipsisMode(EllipsisMode.CENTER)
        }
      }.alignItems(HorizontalAlign.Start).layoutWeight(1)
      if (item.active && item.model.capabilities?.reasoning) {
        Text(labels[this.effort] || this.effort).fontColor(muted).fontSize(15)
        Image($r('app.media.ic_down')).width(13).height(13).rotate({ angle: -90 })
      }
    }.width('100%').constraintSize({ minHeight: 48 }).padding({ left: 14, right: 14, top: 6, bottom: 6 })
      .backgroundColor(item.active ? glass : Color.Transparent).borderRadius(14)
      .id(item.active ? 'model.current' : 'model.option').onClick(() => this.pick(item.model))
  }

  build() {
    Column() {
      Row() {
        Button() { Image(this.detail ? $r('app.media.ic_back') : $r('app.media.ic_close')).width(18).height(18) }
          .width(48).height(48).padding(0).backgroundColor(glass).accessibilityText(this.detail ? '返回' : '关闭')
          .id('model.back').onClick(() => {
            if (this.detail) this.detail = false
            else this.close()
          })
        Text(this.detail && this.selected ? modelName(this.selected) : '模型').layoutWeight(1).fontSize(17)
          .textAlign(TextAlign.Center).fontWeight(FontWeight.Bold).maxLines(1).fontColor(ink)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.saving) { LoadingProgress().width(48).height(32).color(ink) }
        else if (this.detail) {
          Button('完成').fontColor(ink).fontSize(15).width(48).height(48).padding(0)
            .backgroundColor(Color.Transparent).id('model.done').onClick(this.close)
        } else { Blank().width(48) }
      }.width('100%').padding({ left: 16, right: 16 })
      if (this.error) { Text(this.error).fontColor($r('app.color.error')).padding(8) }
      if (this.detail && this.selected) {
        Scroll() { this.effortPage(levels(this.selected)) }.layoutWeight(1).align(Alignment.Top)
      } else {
        if (this.groups.length === 0) {
          Text('没有结果').fontColor(muted).layoutWeight(1)
        } else {
          List() {
            ForEach(this.groups, (group: ModelGroup) => {
              ListItem() {
                Text(group.title).fontColor(muted).fontSize(13).fontWeight(FontWeight.Medium)
                  .padding({ left: 14, top: 14, bottom: 6 })
              }
              ForEach(group.rows, (item: ModelRow) => {
                ListItem() { this.row(item) }
              })
              if (group.current) {
                ListItem() { this.speedRow(speeds(this.selected)) }
              }
            })
          }.height('100%').layoutWeight(1).width('100%').padding({ left: 8, right: 8 })
        }
        Search({ value: this.query, placeholder: '搜索模型' }).height(48).fontColor(ink).placeholderColor(muted)
          .backgroundColor(glass).searchIcon({ color: ink }).margin({ top: 8, left: 28, right: 28, bottom: 28 })
          .onChange(value => this.filter(value)).id('model.search')
      }
    }.width('100%').height('100%').enabled(!this.saving).id('model.sheet')
  }
}
