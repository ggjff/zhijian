<p align="center">
  <img src="Resources/Assets.xcassets/AppIcon.appiconset/icon-1024.png" width="120" alt="知简图标">
</p>

# 知简 (Zhijian)

原生 SwiftUI 知乎客户端，iOS 18.4+，无第三方依赖。iOS 26+ 自动适配液态玻璃。

更新与反馈：[Telegram 频道「叶子🍃」](https://t.me/shuyezit)

功能：推荐 / 热榜 / 关注、问题与回答详情、文章阅读、视频播放、评论与楼中楼、
搜索、个人主页、赞同 / 收藏 / 关注、网页登录与游客模式。

## 设计原则：只看不发

知简只做阅读：不写回答、不写文章、不发想法、不提问题、不发评论。
赞同、收藏、关注这类轻量互动保留，创作类功能一律不做。

## 安装

SideStore / AltStore 添加源：

```
https://raw.githubusercontent.com/ggjff/zhijian/main/apps.json
```

Release 里是未签名 IPA，需自签安装。最低 iOS 18.4。

内置 Safari 扩展「知简跳转」：知乎页面右下角浮动按钮一键跳知简，
在 设置→Safari→扩展 里开启并允许访问 zhihu.com。
注意：扩展会多占一个 App ID。用免费 Apple ID 自签（SideStore/AltStore）
时，7 天内最多注册 10 个 App ID，安装/刷新报 App ID 不够多半是这个原因；
用证书签（付费开发者/企业证书）没有这个限制。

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

上游与参考项目：

- [huamurui/zhihu-minus-minus](https://github.com/huamurui/zhihu-minus-minus)
  （知乎--，GPL-3.0）：接口逻辑（登录拦截、x-zse-96 签名、端点与
  include 参数、收藏/通知/不感兴趣/表情目录等接口形状）参考并移植自此项目。
- [kangyun1994/zhihu-plus-plus-swift](https://github.com/kangyun1994/zhihu-plus-plus-swift)
  （AGPL-3.0）：仅借鉴思路（URL 白名单、Cookie 合并、风控验证页），未复制代码。
- [zly2006/zhihu-plus-plus](https://github.com/zly2006/zhihu-plus-plus)
  （AGPL-3.0）：仅借鉴思路（401 登录超时甄别、请求预算、盐选/广告过滤），未复制代码。
- [zhihulite/Hydrogen](https://github.com/zhihulite/Hydrogen)（MIT）：
  仅借鉴思路（验证熔断）。
- [ashshay/bifu](https://github.com/ashshay/bifu)（AGPL-3.0）：
  仅借鉴思路（风控识别条件），未复制代码。

本项目以 GPL-3.0 发布，见 [LICENSE](LICENSE)。

本项目不是知乎官方产品，与知乎及其关联公司不存在隶属、授权或背书关系。
依赖非公开接口，知乎服务端变化可能导致部分功能失效。仅供学习交流。
