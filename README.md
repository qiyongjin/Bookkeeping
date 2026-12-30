# 小七记

Flutter 本地账本 · Android / iOS

[下载小七记](https://github.com/qiyongjin/Bookkeeping/releases/latest) · [首个公开版本 v0.1.0](https://github.com/qiyongjin/Bookkeeping/releases/tag/v0.1.0)

收支、转账、分组账户、定时模板、年度财报。

首次使用点「新建账本」，或在「我的 → 本地迁移」恢复备份。

账本右侧「…」可按年归档、整本归档或删除。归档可恢复，删除不可撤销。各账本账户独立。点击流水可编辑。

Android「我的 → 自动记账」可选微信、支付宝，也可点「添加监听应用」搜索其他应用。绑定账户、授权后开启。自选应用的收支需确认，未识别的请手动补记。

仅本机处理，不保存通知原文。恢复账本前请先处理待确认账单，恢复后需重新设置。

「我的 → 意见反馈」支持文字和图片。公开版仅在本机保存反馈，不随账本备份。

「我的 → 本地迁移」可加密备份全部账本。请记住密码，无法找回。

恢复 `.qi` 或 `.qingji` 会替换全部账本。导入 JSON 只替换当前账本。

票据图片单独保存，随账本备份。

定时仅记账，重开自动补记。中国大陆日历支持 2026–2027 年。

## 开发

运行 `flutter run`。测试 `flutter test`。

可选反馈上传至 `https://qyjai.com/api/feedback`。打包时用 `--dart-define-from-file=feedback.local.json` 传入 `FEEDBACK_PUBLIC_KEY`（PEM）和 `FEEDBACK_SIGNING_KEY`。勿提交密钥。
