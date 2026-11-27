# JetBrowser

专为 iOS 15.0+（重点调优 **iPhone 11 / iOS 16.4.1 / 4GB RAM / TrollStore**）打造的超轻量现代主力默认浏览器（`com.lili.jetbrowser`）。

- **完整立项与开发实施方案**：[`docs/PLAN.md`](docs/PLAN.md)
- **核心特性规划（`v0.1.0`）**：
  - 支持注册为 **iOS 系统默认浏览器**（`http` / `https`）+ **系统锁定模式自动豁免联动**（`LockdownBypass`）+ 一键跳外部浏览器（`Reynard` / 系统 Safari）兜底
  - **iOS 16.4 WebKit 软内核满血升级**（ES2023–ES2026 标准库垫片 + 解锁 WebKit 隐藏现代特性 + Safari 18.4 智能 UA 伪装）
  - **GitHub Gist / 仓库双向书签云同步**（原生增量合并 + 兼容电脑端 `Floccus` `.html` / `.xbel`）+ 巨魔一键只读导入本机原厂 Safari 书签库
  - **单手底部灵动悬浮地址栏**（横滑秒切标签、支持设置切回顶部）+ 0 内存原生起始页 + 多账号物理隔离分身标签与无痕空间
  - **轻量油猴脚本引擎（`.user.js`）** + 与 **Loon** 互补的零冗余 DOM 防恶意弹窗与残余空白框净化
  - **4GB 内存闲置标签无损脱水休眠**（保留阅读位置 `yRatio`）+ 前后台 Jetsam 防杀守护 + 待机 0% CPU 零耗电

