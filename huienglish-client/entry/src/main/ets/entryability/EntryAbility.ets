import { AbilityConstant, UIAbility, Want } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { Pronouncer } from '../core/speech/Pronouncer';
import { DictStore } from '../core/dict/DictStore';
import { ApiClient } from '../core/http/ApiClient';

export default class EntryAbility extends UIAbility {
  private authReady: Promise<void> = Promise.resolve();

  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    DictStore.get().load(this.context);
    Pronouncer.init(this.context);
    this.authReady = ApiClient.init(this.context);
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    this.authReady.then(() => {
      windowStage.loadContent('pages/Index', (err) => {
        if (err.code) {
          console.error(`loadContent failed: ${JSON.stringify(err)}`);
        }
      });
    }).catch(() => {
      windowStage.loadContent('pages/Index');
    });
  }

  onDestroy(): void {
    Pronouncer.shutdown();
  }
}
