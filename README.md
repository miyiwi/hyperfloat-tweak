# HyperFloat — 巨魔分屏（TrollDualView）注入式改造 v0.1

目标：通过 **TrollFools 注入 dylib 到 `巨魔分屏` 主程序**，保留其小窗托管、窗内触摸、后台保活，只替换外壳的交互与外观。

当前是 **v0.1 标定版**。因为原始 App 闭源，第一版先做两类事：
1. 用 hook 把新增的 `HFTopBar` / `HFResizeCorner` 挂到宿主窗口上，验证注入、窗口归属和坐标；
2. 运行时把宿主类的方法列表、窗口 frame、手势回调打到诊断浮层和 NSLog，用于 v0.2 精确定位原始“右下缩放角 / 底部小横条 / 顶部触发区 / 侧栏动画”的具体实现。

## 目录

- `tweak/`：dylib 源码（Objective-C，纯公开 UIKit API）
  - `HFConfig.h/.m`：尺寸、颜色、时长等可调参数
  - `HFLog.h/.m`：NSLog + 屏幕诊断浮层（不拦截触摸）
  - `HFTopBar.h/.m`：小窗顶部黑色半透明短横条（宽约窗口 1/4，热区放大；拖动移窗、点击展开菜单）
  - `HFResizeHandle.h/.m`：左下角圆弧缩放抓手（放大热区）
  - `HFBootstrap.m`：入口与 hook；标定日志
  - `HFCrash.m`：异常日志
  - `Makefile`：Theos 构建
- `build.sh` / `build.py`：在 macOS 上构建 `output/HyperFloat.dylib`

## 构建（需要 macOS）

```bash
brew install ldid                       # 如未安装
git clone --recursive https://github.com/theos/theos.git ~/theos
export THEOS=~/theos
./build.sh
```

产物：`output/HyperFloat.dylib`。

## 注入（TrollFools）

1. 手机打开 TrollFools，找到 **巨魔分屏**（`com.thefool.TrollDualView`）。
2. 注入 → 选择 `HyperFloat.dylib`（或把 dylib 打成 zip 文件后选择）。
3. 启动巨魔分屏，进入一个小窗。

## v0.1 预期现象 / 标定方法

- 启动后屏幕顶部出现一块黑底绿字的诊断浮层（最多 9 行，不拦截触摸），显示 `loaded bid=... inHost=1`。
- 打开一个小窗后，应能看到：
  - 小窗内顶部居中的一小条黑色半透明胶囊（宽约小窗 1/4，热区比它大很多）；
  - 小窗左下角的细圆弧抓手；
  - 小窗投影。
- 点一下黑色短条 → 弹出“关闭 / 最小化 / 全屏”菜单；关闭、最小化会尝试调用宿主 `HudViewController` 的 `close:` / `minus:`；全屏 v0.1 仅记录日志。
- 拖黑色短条 → 移动小窗（通过修改宿主 `UIWindow.center`）。
- 拖左下圆弧热区 → 改变小窗 `frame`（向左/下拖放大，向右/上拖缩小）。
- 如果浮层或新增控件没出现，或者小窗移动/缩放异常，把屏幕截图 + 顶部浮层文字发我。

## v0.1 尚未完成（按计划在 v0.2+）

- 删除原右下缩放角、原底部小横条、原顶部触发区（需先通过标定日志确认宿主控件位置与手势 target）。
- 侧栏改为贴右的毛玻璃竖条（`HFSidebar` 材质/动画已设计，等定位宿主 `ApplicationHomeController` 的 `minusTableView / minusEffectView / bezier` 动画后接入）。
- 菜单“全屏”接入宿主实际实现。
- 小窗内缩放/移动最终应改为调用宿主自己的布局更新逻辑（v0.1 先直接改 `UIWindow.frame`，由宿主 `bounds` KVO 带动重排；如宿主有其他布局约束，需要改用宿主方法）。

## 风险

- TrollFools 注入改变原 App 的签名/二进制，属非官方改造；请备份并在次要环境中先试。
- 原 App 基于 FrontBoard 私有 API，系统升级、原 App 更新或其它插件冲突都可能导致不稳定。
