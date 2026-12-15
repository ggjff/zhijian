# 知简 (Zhijian)

原生 SwiftUI 知乎客户端（核心版），iOS 18.4+，无第三方依赖。

更新与反馈：[Telegram 频道「叶子🍃」](https://t.me/shuyezit)

功能：推荐 / 热榜 / 关注、问题与回答详情、文章阅读、评论与楼中楼、
搜索、个人主页、赞同 / 收藏 / 关注、网页登录与游客模式。

## 安装

SideStore / AltStore 添加源：

```
https://raw.githubusercontent.com/ggjff/zhijian/main/apps.json
```

Release 里是未签名 IPA，需自签安装。最低 iOS 18.4。

## 构建

XcodeGen 生成工程，图标由 `scripts/generate_icons.py` 在 CI 里生成
（旧版单字「知」：浅色白底蓝字 / 深色黑底蓝字 / 染色灰阶）。

```
brew install xcodegen
python3 scripts/generate_icons.py
xcodegen generate
open Zhijian.xcodeproj
```

## 致谢与许可

接口逻辑（登录拦截、x-zse-96 签名、端点与 include 参数）参考并移植自
[huamurui/zhihu-minus-minus](https://github.com/huamurui/zhihu-minus-minus)
（知乎--，GPL-3.0）。本项目同样以 GPL-3.0 发布，见 [LICENSE](LICENSE)。

本项目不是知乎官方产品，与知乎及其关联公司不存在隶属、授权或背书关系。
依赖非公开接口，知乎服务端变化可能导致部分功能失效。仅供学习交流。
