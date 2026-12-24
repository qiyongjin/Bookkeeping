# 小七记

Flutter 本地账本 · Android / iOS

[下载安装包](https://github.com/qiyongjin/Bookkeeping/releases/latest)

收支、转账、分组账户、定时模板、年度财报。

「我的」可管理账户和分类。

「我的 → 意见反馈」可提交文字和图片。反馈记录不随账本备份。

上传到 `https://qyjai.com/api/feedback`。本地打包用 `--dart-define-from-file=feedback.local.json`，传入 `FEEDBACK_PUBLIC_KEY`（PEM）和 `FEEDBACK_SIGNING_KEY`。不配则仅本地保存。勿提交密钥。

「我的 → 本地迁移」可加密备份全部账本。请记住密码，无法找回。

恢复 `.qi` 或旧版 `.qingji` 会替换全部账本。导入旧版 JSON 只替换当前账本。

票据图片单独保存，随账本备份。旧版「小戚记」备份仍可恢复。

定时仅记账，重开自动补记。中国大陆日历支持 2026–2027 年。

运行 `flutter run`。测试 `flutter test`。
