import { Configuration, ConfigurationConstant, UIAbility } from '@kit.AbilityKit'
import { window } from '@kit.ArkUI'
import { applyPrefs, readPrefs } from '../Preferences'
import { phonePrefs } from '../Protocol'

export default class EntryAbility extends UIAbility {
  private main?: window.Window

  onWindowStageCreate(stage: window.WindowStage): void {
    try {
      applyPrefs(this.context, readPrefs(this.context))
    } catch {
      applyPrefs(this.context, phonePrefs(''))
    }
    stage.loadContent('pages/Index').then(() => {
      this.main = stage.getMainWindowSync()
      this.syncBars(this.context.config)
    }).catch(() => {})
  }

  onWindowStageDestroy(): void {
    this.main = undefined
  }

  onConfigurationUpdate(config: Configuration): void {
    this.syncBars(config)
  }

  private syncBars(config: Configuration): void {
    if (!this.main) return
    const light = config.colorMode === ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT
    const bg = light ? '#F2F2F7' : '#1B1B1F'
    const fg = light ? '#17171B' : '#FFFFFF'
    this.main.setWindowSystemBarProperties({
      statusBarColor: bg, navigationBarColor: bg, statusBarContentColor: fg, navigationBarContentColor: fg
    }).catch(() => {})
    this.main.setWindowBackgroundColor(bg)
  }
}
