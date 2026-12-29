import { SaveFile } from './Attachments'
import { Backend } from './Backend'
import { filePath } from './Protocol'
import { ink, bg, muted, glass, line } from './Transcript'

interface Node { name: string; path: string; type: string; children?: Node[] }
interface Tree { files: Node[]; dir?: string }
interface Preview { content?: string; tooLarge?: boolean; truncated?: boolean }

@Component
export struct Files {
  api?: Backend
  space: string = ''
  pane: string = ''
  @State stack: Node[] = []
  @State loading: boolean = false
  @State error: string = ''
  @State preview?: Preview = undefined
  @State rows: Node[] = []
  private lazy: boolean = false

  aboutToAppear(): void {
    this.show([])
  }

  private async show(stack: Node[]): Promise<void> {
    if (!this.api || this.loading) return
    const node = stack[stack.length - 1]
    const root = '/api/workspaces/' + encodeURIComponent(this.space) + '/files'
    const agent = '?pane=' + encodeURIComponent(this.pane)
    this.loading = true
    this.error = ''
    try {
      if (node && node.type !== 'directory') {
        const path = filePath(node.path)
        const endpoint = this.pane ? '/api/herdr/files/content' + agent + '&path=' + encodeURIComponent(node.path) + '&' :
          root + '/' + path + '?'
        this.preview = JSON.parse(await this.api.request(endpoint + 'maxBytes=400000')) as Preview
      } else {
        if (!node || this.lazy) {
          const endpoint = this.pane ? '/api/herdr/files' + agent + '&showHiddenFiles=false&dir=' +
            encodeURIComponent(node?.path ?? '') : root + '?showHiddenFiles=false'
          const tree = JSON.parse(await this.api.request(endpoint)) as Tree
          if (!Array.isArray(tree.files)) throw Error('tree')
          this.lazy = !!this.pane && typeof tree.dir === 'string'
          this.rows = tree.files
        } else {
          this.rows = node.children ?? []
        }
        this.preview = undefined
      }
      this.stack = stack
    } catch {
      this.error = '文件加载失败'
    } finally {
      this.loading = false
    }
  }

  private binary(node: Node): string {
    return this.pane ? '/api/herdr/files/binary?pane=' + encodeURIComponent(this.pane) + '&path=' + encodeURIComponent(node.path) :
      '/api/workspaces/' + encodeURIComponent(this.space) + '/files-binary/' + filePath(node.path)
  }

  build() {
    Column({ space: 12 }) {
      Row({ space: 12 }) {
        if (this.stack.length) {
          Button() { Image($r('app.media.ic_back')).width(22).height(22) }
            .width(48).height(48).padding(0).backgroundColor(glass).accessibilityText('上一级')
            .onClick(() => this.show(this.stack.slice(0, -1)))
        }
        Text(this.stack[this.stack.length - 1]?.name || '文件').fontColor(ink).fontSize(18)
          .fontWeight(FontWeight.Bold).layoutWeight(1).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.loading) { LoadingProgress().width(22).height(22).color(muted) }
      }.width('100%')
      if (this.error) { Text(this.error).fontColor($r('app.color.error')) }
      if (this.preview) {
        if (this.preview.truncated || this.preview.tooLarge) { Text('文件过大，无法完整显示').fontColor(muted) }
        Scroll() {
          Text(this.preview.content ?? '无法预览此文件').fontColor(ink).fontFamily('monospace')
            .fontSize(14).copyOption(CopyOptions.LocalDevice).width('100%')
        }.layoutWeight(1).align(Alignment.TopStart)
      } else {
        if (!this.rows.length && !this.loading && !this.error) { Text('空文件夹').fontColor(muted) }
        List() {
          ForEach(this.rows, (n: Node) => {
            ListItem() {
              Row() {
                Text((n.type === 'directory' ? '▸   ' : '     ') + n.name).fontColor(ink).fontSize(16)
                  .height(48).layoutWeight(1).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                  .onClick(() => this.show(this.stack.concat([n])))
                if (n.type !== 'directory') {
                  SaveFile({ api: this.api, file: { type: 'file', filename: n.name }, route: () => this.binary(n) })
                }
              }.width('100%').border({ width: { bottom: 0.5 }, color: line })
            }
          }, (n: Node) => n.path)
        }.height('100%').layoutWeight(1).width('100%')
      }
    }.backgroundColor(bg).padding(16).width('100%').height('100%')
  }
}
