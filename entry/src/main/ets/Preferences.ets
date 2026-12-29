import { preferences } from '@kit.ArkData'
import { common, ConfigurationConstant } from '@kit.AbilityKit'
import { deviceInfo } from '@kit.BasicServicesKit'
import { PhonePrefs, phonePrefs } from './Protocol'

function storage(context: common.UIAbilityContext): preferences.Preferences {
  return preferences.getPreferencesSync(context, { name: 'phone' })
}

export function readPrefs(context: common.UIAbilityContext): PhonePrefs {
  return phonePrefs(storage(context).getSync('options', '') as string)
}

export function applyPrefs(context: common.UIAbilityContext, next: PhonePrefs, previous?: PhonePrefs): void {
  const app = context.getApplicationContext()
  if (next.appearance !== previous?.appearance) {
    app.setColorMode(next.appearance === 'system' ? ConfigurationConstant.ColorMode.COLOR_MODE_NOT_SET :
      next.appearance === 'light' ? ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT :
        ConfigurationConstant.ColorMode.COLOR_MODE_DARK)
  }
  if (deviceInfo.sdkApiVersion >= 13 && next.textSize !== previous?.textSize) {
    app.setFontSizeScale(next.textSize / 17)
  }
}

export async function savePrefs(context: common.UIAbilityContext, before: PhonePrefs, next: PhonePrefs): Promise<void> {
  const store = storage(context)
  try {
    store.putSync('options', JSON.stringify(next))
    await store.flush()
    applyPrefs(context, next, before)
  } catch (err) {
    store.putSync('options', JSON.stringify(before))
    await store.flush()
    throw err as Error
  }
}
