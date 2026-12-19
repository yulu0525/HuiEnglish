import { router, promptAction } from '@kit.ArkUI';
import { BusinessError } from '@kit.BasicServicesKit';
import { loginComponentManager, LoginWithHuaweiIDButton } from '@kit.AccountKit';
import { ApiClient, LastLoginCredentials } from '../core/http/ApiClient';
import { LoginResult } from '../core/model/Types';

const C_BG: string = '#F6F1E7';
const C_INK: string = '#1F2A26';
const C_SUB: string = '#6B7A74';
const C_PRIMARY: string = '#1F6F5C';
const C_PRIMARY_SOFT: string = '#E7F1ED';
const C_AMBER: string = '#B9722A';
const C_AMBER_SOFT: string = '#F7E7D2';
const C_CARD: string = '#FFFDF8';
const C_LINE: string = '#E6DED0';
const C_INPUT: string = '#F4EFE4';
const C_HINT: string = '#A6B0AA';
const C_ERROR: string = '#9B3B2E';
const C_ERROR_BG: string = '#F6DEDB';
const C_DISABLED: string = '#B9C8C2';

const METHODS: string[] = ['密码登录', '验证码登录', '华为账号'];
const PWD_LOGIN: number = 0;
const PWD_REGISTER: number = 1;
const PWD_RESET: number = 2;
const PWD_CHANGE: number = 3;

@Entry
@Component
struct LoginPage {
  @State methodIndex: number = 0;
  @State pwdMode: number = PWD_LOGIN;
  @State phone: string = '';
  @State password: string = '';
  @State smsCode: string = '';
  @State nickname: string = '';
  @State oldPassword: string = '';
  @State confirmPassword: string = '';
  @State rememberedLogin: boolean = false;
  @State showPassword: boolean = false;
  @State showOldPassword: boolean = false;
  @State showConfirmPassword: boolean = false;
  @State agreed: boolean = false;
  @State sending: boolean = false;
  @State submitting: boolean = false;
  @State countdown: number = 0;
  @State errorMsg: string = '';
  @State noticeMsg: string = '';
  private countdownTimer: number = -1;
  private huaweiController: loginComponentManager.LoginWithHuaweiIDButtonController =
    new loginComponentManager.LoginWithHuaweiIDButtonController()
      .setAgreementStatus(loginComponentManager.AgreementStatus.NOT_ACCEPTED)
      .onClickLoginWithHuaweiIDButton((error: BusinessError,
        credential: loginComponentManager.HuaweiIDCredential) => {
        if (error) {
          this.onHuaweiError(error);
          return;
        }
        if (credential && credential.authorizationCode) {
          this.doHuaweiLogin(credential.authorizationCode);
        }
      });

  aboutToAppear(): void {
    ApiClient.lastLoginCredentials().then((cred: LastLoginCredentials) => {
      if (cred.phone.length > 0) {
        if (this.phone.length === 0) {
          this.phone = cred.phone;
        }
        if (cred.password.length > 0 && this.password.length === 0) {
          this.password = cred.password;
        }
        this.rememberedLogin = cred.password.length > 0;
      }
    }).catch((e: Error) => {
      console.warn(`load last login failed: ${JSON.stringify(e)}`);
    });
  }

  aboutToDisappear(): void {
    this.clearCountdown();
  }

  private clearCountdown(): void {
    if (this.countdownTimer !== -1) {
      clearInterval(this.countdownTimer);
      this.countdownTimer = -1;
    }
  }

  private startCountdown(): void {
    this.clearCountdown();
    this.countdown = 60;
    this.countdownTimer = setInterval(() => {
      if (this.countdown > 1) {
        this.countdown -= 1;
      } else {
        this.countdown = 0;
        this.clearCountdown();
      }
    }, 1000);
  }

  private isPhoneValid(): boolean {
    return /^1[3-9]\d{9}$/.test(this.phone.trim());
  }

  private setError(message: string): void {
    this.errorMsg = message;
    this.noticeMsg = '';
  }

  private setNotice(message: string): void {
    this.noticeMsg = message;
    this.errorMsg = '';
  }

  private ensureAgreed(): boolean {
    if (!this.agreed) {
      this.setError('请先阅读并勾选同意《用户服务协议》与《隐私政策》');
      return false;
    }
    return true;
  }

  private validatePhone(): boolean {
    if (!this.isPhoneValid()) {
      this.setError('请输入正确的 11 位手机号');
      return false;
    }
    return true;
  }

  private switchMethod(index: number): void {
    if (this.methodIndex === index) {
      return;
    }
    this.methodIndex = index;
    this.errorMsg = '';
    this.noticeMsg = '';
  }

  private switchPwdMode(mode: number): void {
    this.pwdMode = mode;
    this.errorMsg = '';
    this.noticeMsg = '';
    this.smsCode = '';
    this.password = '';
    this.nickname = '';
    this.oldPassword = '';
    this.confirmPassword = '';
    this.showPassword = false;
    this.showOldPassword = false;
    this.showConfirmPassword = false;
  }

  private async sendCode(scene: string): Promise<void> {
    if (this.sending || this.countdown > 0) {
      return;
    }
    if (!this.validatePhone()) {
      return;
    }
    this.sending = true;
    this.errorMsg = '';
    this.noticeMsg = '';
    try {
      await ApiClient.sendSms(this.phone.trim(), scene);
      this.setNotice('验证码已发送，5 分钟内有效');
      this.startCountdown();
    } catch (e) {
      this.setError(`验证码发送失败：${(e as Error).message}`);
    }
    this.sending = false;
  }

  private finishLogin(result: LoginResult): void {
    const action: string = result.user.newUser ? '注册并登录成功' : '登录成功';
    promptAction.showToast({ message: action });
    router.back();
  }

  private async doPasswordAction(): Promise<void> {
    if (this.submitting) {
      return;
    }
    if (!this.validatePhone() || !this.ensureAgreed()) {
      return;
    }
    const phone: string = this.phone.trim();
    if (this.pwdMode === PWD_LOGIN) {
      if (this.password.length === 0) {
        this.setError('请输入登录密码');
        return;
      }
    } else if (this.pwdMode === PWD_CHANGE) {
      if (this.nickname.trim().length === 0) {
        this.setError('请输入该账号的昵称');
        return;
      }
      if (this.password.length < 8 || this.password.length > 64) {
        this.setError('新密码长度需为 8-64 位');
        return;
      }
      if (this.password !== this.confirmPassword) {
        this.setError('两次输入的新密码不一致');
        return;
      }
    } else {
      if (this.password.length < 8 || this.password.length > 64) {
        this.setError('密码长度需为 8-64 位');
        return;
      }
      if (this.smsCode.trim().length !== 6) {
        this.setError('请输入 6 位短信验证码');
        return;
      }
    }
    this.submitting = true;
    this.errorMsg = '';
    this.noticeMsg = '';
    try {
      if (this.pwdMode === PWD_LOGIN) {
        const result: LoginResult = await ApiClient.loginByPassword(phone, this.password);
        this.finishLogin(result);
      } else if (this.pwdMode === PWD_REGISTER) {
        const result: LoginResult = await ApiClient.register(phone, this.password, this.smsCode.trim());
        this.finishLogin(result);
      } else if (this.pwdMode === PWD_CHANGE) {
        const newPassword: string = this.password;
        await ApiClient.changePasswordByNickname(phone, this.nickname.trim(), this.oldPassword, newPassword);
        const last: LastLoginCredentials = await ApiClient.lastLoginCredentials();
        if (last.phone === phone) {
          await ApiClient.saveLastLoginCredentials(phone, newPassword);
        }
        this.nickname = '';
        this.oldPassword = '';
        this.confirmPassword = '';
        this.smsCode = '';
        this.showOldPassword = false;
        this.showConfirmPassword = false;
        this.pwdMode = PWD_LOGIN;
        this.password = newPassword;
        this.showPassword = false;
        this.setNotice('密码修改成功，已填入新密码，可直接登录');
      } else {
        await ApiClient.resetPassword(phone, this.smsCode.trim(), this.password);
        this.pwdMode = PWD_LOGIN;
        this.password = '';
        this.smsCode = '';
        this.showPassword = false;
        this.setNotice('密码已重置，请使用新密码登录');
      }
    } catch (e) {
      this.setError(`${(e as Error).message}`);
    }
    this.submitting = false;
  }

  private async doSmsLogin(): Promise<void> {
    if (this.submitting) {
      return;
    }
    if (!this.validatePhone() || !this.ensureAgreed()) {
      return;
    }
    if (this.smsCode.trim().length !== 6) {
      this.setError('请输入 6 位短信验证码');
      return;
    }
    this.submitting = true;
    this.errorMsg = '';
    this.noticeMsg = '';
    try {
      const result: LoginResult = await ApiClient.loginBySms(this.phone.trim(), this.smsCode.trim());
      this.finishLogin(result);
    } catch (e) {
      this.setError(`${(e as Error).message}`);
    }
    this.submitting = false;
  }

  private onHuaweiError(error: BusinessError): void {
    const code: number = error.code;
    if (code === 1001502001) {
      this.setError('当前设备尚未登录华为账号，请先到系统设置登录华为账号，或使用密码 / 验证码登录');
    } else if (code === 1001502012) {
      this.setError('已取消华为账号授权');
    } else if (code === 1001502014) {
      this.setError('应用尚未完成华为账号权限配置，请先使用密码或验证码登录');
    } else if (code === 1001502003) {
      this.setError('华为账号校验失败：Client ID 不正确，或当前签名 Profile 未绑定该应用（请在 DevEco「Project Structure > Signing Configs」勾选关联注册应用重新签名，或改用手动签名）');
    } else if (code === 1001500001) {
      this.setError('应用签名证书校验失败，请检查 AGC 配置的包名与证书指纹');
    } else if (code === 1005300001) {
      this.setError('请先阅读并勾选同意《用户服务协议》与《隐私政策》');
    } else if (code === 12300001 || code === 1001502009) {
      this.setError('华为账号服务暂不可用，请稍后重试或使用其他登录方式');
    } else if (code === 1001502005) {
      this.setError('网络异常，请检查网络后重试');
    } else {
      this.setError(`华为账号登录失败（${code}）：${error.message}`);
    }
  }

  private async doHuaweiLogin(authorizationCode: string): Promise<void> {
    if (this.submitting) {
      return;
    }
    if (!this.ensureAgreed()) {
      return;
    }
    this.submitting = true;
    this.errorMsg = '';
    this.noticeMsg = '';
    try {
      const result: LoginResult = await ApiClient.loginByHuawei(authorizationCode);
      this.finishLogin(result);
    } catch (e) {
      this.setError(`华为账号登录失败：${(e as Error).message}`);
    }
    this.submitting = false;
  }

  @Builder
  MethodTab(index: number, title: string) {
    Text(title)
      .fontSize(14)
      .fontWeight(this.methodIndex === index ? FontWeight.Bold : FontWeight.Medium)
      .fontColor(this.methodIndex === index ? C_PRIMARY : C_SUB)
      .textAlign(TextAlign.Center)
      .height(38)
      .layoutWeight(1)
      .backgroundColor(this.methodIndex === index ? C_CARD : '#00000000')
      .borderRadius(11)
      .shadow(this.methodIndex === index ? {
        radius: 8,
        color: '#1A1F2A26',
        offsetX: 0,
        offsetY: 2
      } : { radius: 0, color: '#00000000', offsetX: 0, offsetY: 0 })
      .onClick(() => {
        this.switchMethod(index);
      })
  }

  @Builder
  FieldLabel(text: string) {
    Text(text)
      .fontSize(13)
      .fontColor(C_SUB)
      .width('100%')
      .margin({ top: 4 })
  }

  @Builder
  PhoneField() {
    this.FieldLabel('手机号')
    TextInput({ placeholder: '请输入 11 位手机号', text: this.phone })
      .height(48)
      .width('100%')
      .maxLength(11)
      .type(InputType.PhoneNumber)
      .fontSize(16)
      .fontColor(C_INK)
      .placeholderColor(C_HINT)
      .backgroundColor(C_INPUT)
      .borderRadius(12)
      .padding({ left: 14, right: 14 })
      .onChange((value: string) => {
        this.phone = value;
        this.errorMsg = '';
      })
  }

  @Builder
  PasswordField(label: string, placeholder: string) {
    this.FieldLabel(label)
    Row() {
      TextInput({ placeholder: placeholder, text: this.password })
        .layoutWeight(1)
        .height(48)
        .maxLength(64)
        .type(this.showPassword ? InputType.Normal : InputType.Password)
        .fontSize(16)
        .fontColor(C_INK)
        .placeholderColor(C_HINT)
        .backgroundColor(C_INPUT)
        .borderRadius(12)
        .padding({ left: 14, right: 8 })
        .onChange((value: string) => {
          this.password = value;
          this.errorMsg = '';
        })
      Text(this.showPassword ? '隐藏' : '显示')
        .fontSize(13)
        .fontColor(C_PRIMARY)
        .width(46)
        .textAlign(TextAlign.Center)
        .onClick(() => {
          this.showPassword = !this.showPassword;
        })
    }
    .width('100%')
    .backgroundColor(C_INPUT)
    .borderRadius(12)
  }

  @Builder
  NicknameField() {
    this.FieldLabel('账号昵称')
    TextInput({ placeholder: '请输入该手机号账号的昵称', text: this.nickname })
      .height(48)
      .width('100%')
      .maxLength(32)
      .fontSize(16)
      .fontColor(C_INK)
      .placeholderColor(C_HINT)
      .backgroundColor(C_INPUT)
      .borderRadius(12)
      .padding({ left: 14, right: 14 })
      .onChange((value: string) => {
        this.nickname = value;
        this.errorMsg = '';
      })
  }

  @Builder
  OldPasswordField() {
    this.FieldLabel('旧密码（账号尚未设置密码时可留空）')
    Row() {
      TextInput({ placeholder: '请输入旧密码，无密码可留空', text: this.oldPassword })
        .layoutWeight(1)
        .height(48)
        .maxLength(64)
        .type(this.showOldPassword ? InputType.Normal : InputType.Password)
        .fontSize(16)
        .fontColor(C_INK)
        .placeholderColor(C_HINT)
        .backgroundColor(C_INPUT)
        .borderRadius(12)
        .padding({ left: 14, right: 8 })
        .onChange((value: string) => {
          this.oldPassword = value;
          this.errorMsg = '';
        })
      Text(this.showOldPassword ? '隐藏' : '显示')
        .fontSize(13)
        .fontColor(C_PRIMARY)
        .width(46)
        .textAlign(TextAlign.Center)
        .onClick(() => {
          this.showOldPassword = !this.showOldPassword;
        })
    }
    .width('100%')
    .backgroundColor(C_INPUT)
    .borderRadius(12)
  }

  @Builder
  ConfirmPasswordField() {
    this.FieldLabel('确认新密码')
    Row() {
      TextInput({ placeholder: '再次输入新密码', text: this.confirmPassword })
        .layoutWeight(1)
        .height(48)
        .maxLength(64)
        .type(this.showConfirmPassword ? InputType.Normal : InputType.Password)
        .fontSize(16)
        .fontColor(C_INK)
        .placeholderColor(C_HINT)
        .backgroundColor(C_INPUT)
        .borderRadius(12)
        .padding({ left: 14, right: 8 })
        .onChange((value: string) => {
          this.confirmPassword = value;
          this.errorMsg = '';
        })
      Text(this.showConfirmPassword ? '隐藏' : '显示')
        .fontSize(13)
        .fontColor(C_PRIMARY)
        .width(46)
        .textAlign(TextAlign.Center)
        .onClick(() => {
          this.showConfirmPassword = !this.showConfirmPassword;
        })
    }
    .width('100%')
    .backgroundColor(C_INPUT)
    .borderRadius(12)
  }

  @Builder
  SmsCodeField(scene: string) {
    this.FieldLabel('短信验证码')
    Row({ space: 10 }) {
      TextInput({ placeholder: '6 位验证码', text: this.smsCode })
        .layoutWeight(1)
        .height(48)
        .maxLength(6)
        .type(InputType.Number)
        .fontSize(16)
        .fontColor(C_INK)
        .placeholderColor(C_HINT)
        .backgroundColor(C_INPUT)
        .borderRadius(12)
        .padding({ left: 14, right: 14 })
        .onChange((value: string) => {
          this.smsCode = value;
          this.errorMsg = '';
        })
      Button(this.countdown > 0 ? `${this.countdown}s` : (this.sending ? '发送中' : '获取验证码'))
        .height(48)
        .width(108)
        .fontSize(13)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.countdown > 0 ? C_SUB : C_PRIMARY)
        .backgroundColor(this.countdown > 0 ? '#EFE9DD' : C_PRIMARY_SOFT)
        .borderRadius(12)
        .enabled(!this.sending && this.countdown === 0)
        .onClick(() => {
          this.sendCode(scene);
        })
    }
    .width('100%')
  }

  @Builder
  SubmitButton(text: string, loadingText: string, action: () => void) {
    Button(this.submitting ? loadingText : text)
      .width('100%')
      .height(50)
      .fontSize(16)
      .fontWeight(FontWeight.Medium)
      .fontColor(Color.White)
      .backgroundColor(this.submitting ? C_DISABLED : C_PRIMARY)
      .borderRadius(14)
      .enabled(!this.submitting)
      .onClick(() => {
        action();
      })
  }

  @Builder
  PasswordPanel() {
    Column({ space: 10 }) {
      if (this.pwdMode !== PWD_LOGIN) {
        Row() {
          Text(this.pwdMode === PWD_REGISTER ? '注册新账号'
            : (this.pwdMode === PWD_CHANGE ? '修改登录密码' : '重置登录密码'))
            .fontSize(16)
            .fontWeight(FontWeight.Medium)
            .fontColor(C_INK)
          Blank()
          Text('返回登录')
            .fontSize(13)
            .fontColor(C_PRIMARY)
            .padding({ top: 4, bottom: 4, left: 8 })
            .onClick(() => {
              this.switchPwdMode(PWD_LOGIN);
            })
        }
        .width('100%')
      }

      this.PhoneField()

      if (this.pwdMode === PWD_LOGIN) {
        this.PasswordField('密码', '请输入登录密码')
        if (this.rememberedLogin) {
          Text('已自动填入上次登录的账号与密码')
            .fontSize(11)
            .fontColor(C_SUB)
            .width('100%')
        }
        Row() {
          Text('注册新账号')
            .fontSize(13)
            .fontColor(C_PRIMARY)
            .padding({ top: 4, bottom: 4, right: 8 })
            .onClick(() => {
              this.switchPwdMode(PWD_REGISTER);
            })
          Blank()
          Row({ space: 6 }) {
            Text('修改密码')
              .fontSize(13)
              .fontColor(C_PRIMARY)
              .padding({ top: 4, bottom: 4, left: 4, right: 4 })
              .onClick(() => {
                this.switchPwdMode(PWD_CHANGE);
              })
            Text('忘记密码？')
              .fontSize(13)
              .fontColor(C_SUB)
              .padding({ top: 4, bottom: 4, left: 4 })
              .onClick(() => {
                this.switchPwdMode(PWD_RESET);
              })
          }
        }
        .width('100%')
        .margin({ top: 2 })

        this.SubmitButton('登录', '登录中...', () => {
          this.doPasswordAction();
        })
        Text('还没有密码？可用验证码登录（自动注册），或点上方「注册新账号」设置密码。')
          .fontSize(11)
          .fontColor(C_SUB)
          .width('100%')
      } else if (this.pwdMode === PWD_REGISTER) {
        this.SmsCodeField('register')
        this.PasswordField('设置登录密码', '8-64 位，建议字母加数字')
        this.SubmitButton('注册并登录', '注册中...', () => {
          this.doPasswordAction();
        })
        Text('注册后可使用手机号 + 密码登录，也可继续使用验证码或华为账号登录。')
          .fontSize(11)
          .fontColor(C_SUB)
          .width('100%')
      } else if (this.pwdMode === PWD_CHANGE) {
        this.NicknameField()
        this.OldPasswordField()
        this.PasswordField('新密码', '8-64 位，建议字母加数字')
        this.ConfirmPasswordField()
        this.SubmitButton('修改密码', '提交中...', () => {
          this.doPasswordAction();
        })
        Text('核对该手机号账号的昵称一致即可修改；账号尚未设置密码时无需填写旧密码。修改成功后其他设备登录状态会失效。')
          .fontSize(11)
          .fontColor(C_SUB)
          .width('100%')
          .lineHeight(17)
      } else {
        this.SmsCodeField('reset')
        this.PasswordField('新密码', '8-64 位，建议字母加数字')
        this.SubmitButton('重置密码', '提交中...', () => {
          this.doPasswordAction();
        })
        Text('重置成功后旧密码立即失效，请使用新密码登录。')
          .fontSize(11)
          .fontColor(C_SUB)
          .width('100%')
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  SmsPanel() {
    Column({ space: 10 }) {
      this.PhoneField()
      this.SmsCodeField('login')
      this.SubmitButton('登录 / 注册', '登录中...', () => {
        this.doSmsLogin();
      })
      Text('未注册的手机号验证通过后将自动创建账号。')
        .fontSize(11)
        .fontColor(C_SUB)
        .width('100%')
      Text('开发环境短信为 Mock 通道，验证码会打印在服务端日志中。')
        .fontSize(11)
        .fontColor(C_AMBER)
        .width('100%')
        .backgroundColor(C_AMBER_SOFT)
        .padding({ left: 10, right: 10, top: 8, bottom: 8 })
        .borderRadius(8)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  HuaweiPanel() {
    Column({ space: 14 }) {
      Column({ space: 8 }) {
        Text('华为账号')
          .fontSize(24)
          .fontWeight(FontWeight.Bold)
          .fontColor(C_INK)
        Text('使用当前设备登录的华为账号一键授权，无需输入密码。')
          .fontSize(13)
          .fontColor(C_SUB)
          .textAlign(TextAlign.Center)
          .lineHeight(20)
      }
      .width('100%')
      .alignItems(HorizontalAlign.Center)
      .padding({ top: 10, bottom: 6 })

      LoginWithHuaweiIDButton({
        params: {
          style: loginComponentManager.Style.BUTTON_WHITE_OUTLINE,
          borderRadius: 24,
          loginType: loginComponentManager.LoginType.ID,
          supportDarkMode: true
        },
        controller: this.huaweiController
      })
        .width('100%')
        .height(48)

      Text('授权后将获取华为账号绑定的 openID / unionID 用于登录，不会读取其他账号信息。')
        .fontSize(11)
        .fontColor(C_SUB)
        .width('100%')
        .lineHeight(17)

      Text('需配置与当前应用绑定的 Client ID 和签名 Profile（未绑定 AGC 应用的自动签名会导致 1001502003）；若校验失败，可改用密码 / 验证码登录。')
        .fontSize(11)
        .fontColor(C_SUB)
        .width('100%')
        .backgroundColor(C_PRIMARY_SOFT)
        .padding({ left: 10, right: 10, top: 8, bottom: 8 })
        .borderRadius(8)
        .lineHeight(17)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  build() {
    Column() {
      Row({ space: 6 }) {
        Text('‹ 返回')
          .fontSize(16)
          .fontColor(C_PRIMARY)
          .padding({ right: 8 })
          .onClick(() => {
            router.back();
          })
        Blank()
        Text('慧英语账号')
          .fontSize(14)
          .fontColor(C_SUB)
      }
      .width('100%')
      .padding({ left: 16, right: 18, top: 14, bottom: 2 })

      Scroll() {
        Column() {
          // 品牌头部
          Column({ space: 8 }) {
            Image($r('app.media.startIcon'))
              .width(72)
              .height(72)
              .borderRadius(18)
              .objectFit(ImageFit.Cover)
              .shadow({ radius: 16, color: '#2A1F2A26', offsetX: 0, offsetY: 6 })
            Text('欢迎回到慧英语')
              .fontSize(25)
              .fontWeight(FontWeight.Bold)
              .fontColor(C_INK)
              .margin({ top: 6 })
            Text('登录后同步生词本、学习报表与 AI 生成额度')
              .fontSize(13)
              .fontColor(C_SUB)
          }
          .width('100%')
          .alignItems(HorizontalAlign.Center)
          .padding({ top: 10, bottom: 18 })

          // 登录方式切换
          Row() {
            ForEach(METHODS, (title: string, index: number) => {
              this.MethodTab(index, title)
            }, (title: string) => title)
          }
          .width('100%')
          .padding(4)
          .backgroundColor('#ECE5D8')
          .borderRadius(15)

          // 表单卡片
          Column() {
            if (this.methodIndex === 0) {
              this.PasswordPanel()
            } else if (this.methodIndex === 1) {
              this.SmsPanel()
            } else {
              this.HuaweiPanel()
            }
          }
          .width('100%')
          .padding(16)
          .margin({ top: 12 })
          .backgroundColor(C_CARD)
          .borderRadius(18)
          .border({ width: 1, color: C_LINE })
          .shadow({ radius: 14, color: '#121F2A26', offsetX: 0, offsetY: 4 })

          if (this.errorMsg.length > 0) {
            Text(this.errorMsg)
              .fontSize(13)
              .fontColor(C_ERROR)
              .width('100%')
              .padding({ left: 12, right: 12, top: 10, bottom: 10 })
              .margin({ top: 12 })
              .backgroundColor(C_ERROR_BG)
              .borderRadius(10)
          }
          if (this.noticeMsg.length > 0) {
            Text(this.noticeMsg)
              .fontSize(13)
              .fontColor(C_PRIMARY)
              .width('100%')
              .padding({ left: 12, right: 12, top: 10, bottom: 10 })
              .margin({ top: 12 })
              .backgroundColor(C_PRIMARY_SOFT)
              .borderRadius(10)
          }

          // 协议勾选
          Row() {
            Checkbox({ name: 'loginAgreement', group: 'loginAgreementGroup' })
              .select(this.agreed)
              .width(20)
              .height(20)
              .selectedColor(C_PRIMARY)
              .onChange((value: boolean) => {
                this.agreed = value;
                this.huaweiController.setAgreementStatus(value ?
                  loginComponentManager.AgreementStatus.ACCEPTED :
                  loginComponentManager.AgreementStatus.NOT_ACCEPTED);
                if (value && this.errorMsg.startsWith('请先')) {
                  this.errorMsg = '';
                }
              })
            Text() {
              Span('我已阅读并同意')
                .fontSize(12)
                .fontColor(C_SUB)
              Span('《用户服务协议》')
                .fontSize(12)
                .fontColor(C_PRIMARY)
                .onClick(() => {
                  promptAction.showToast({ message: '用户服务协议将在正式上线前提供' });
                })
              Span('与')
                .fontSize(12)
                .fontColor(C_SUB)
              Span('《隐私政策》')
                .fontSize(12)
                .fontColor(C_PRIMARY)
                .onClick(() => {
                  promptAction.showToast({ message: '隐私政策将在正式上线前提供' });
                })
            }
            .layoutWeight(1)
            .margin({ left: 8 })
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)
          .padding({ left: 4, right: 4, top: 14, bottom: 6 })

          Text('未登录也可以离线背词和复习；登录后数据可同步到云端。')
            .fontSize(11)
            .fontColor(C_SUB)
            .width('100%')
            .textAlign(TextAlign.Center)
            .padding({ bottom: 18 })
        }
        .width('100%')
        .padding({ left: 18, right: 18 })
      }
      .layoutWeight(1)
      .align(Alignment.Top)
      .scrollBar(BarState.Off)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(C_BG)
  }
}
