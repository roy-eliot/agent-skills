# UI 复现（CDP）细则

命令形式：`CDP_PORT=<local.cdp_port.browser> CDP_TARGET=<URL 片段> <绝对路径>/cdp.mjs <命令>`，所有命令见 cdp.mjs 文件头。`$W` 指 SKILL.md 第 2 节的工作目录。

- **点按钮**：用 `clicktext <文字>`。匹配到多个时会报错并列出候选，再用 `clicktext <文字> <序号>`。`find <文字>` 只列出不点击。
  - 不要按截图量坐标去点：截图像素是 CSS 像素乘以 devicePixelRatio（常见是 2）。`click <x> <y>` 用的是 CSS 像素。
- **等状态出现**：用 `wait '<js 表达式>' <秒>`，不要手写 sleep 轮询。
- **登录**：先 `eval location.href` 看是否已经登录，再填表单。QA 登录表单的字段见 environments.md。
- **目标页**：打开了多个页面时，必须用 `CDP_TARGET` 指定，否则可能截到无关的页面。先用 `pages` 看有哪些页面。`CDP_TARGET` 匹配到多个页面会直接报错，这时要写得更具体，比如写到路由或会话 ID。
- **错误处理**：命令出错或页面抛异常时，脚本以非 0 退出。以退出码为准，不要以为“没报错就是成功”。
- **启动浏览器**：`chrome --remote-debugging-port=<端口> --user-data-dir=$(mktemp -d) --window-size=1440,900 <url>`。
  - 服务器上没有图形界面时，加 `--headless=new`；用 root 运行还要加 `--no-sandbox`。
  - headless 模式启动时只能开一个页面，第二个页面用 `curl -X PUT 'http://127.0.0.1:<端口>/json/new?<url>'` 打开。
  - macOS 上 Chrome 的路径是 `/Applications/Google Chrome.app/Contents/MacOS/Google Chrome`。
  - **在服务器或 Docker 里运行**：
    - **必须装中文字体**，否则截图里的中文全是方块，这样的截图不能当证据：
      - Debian/Ubuntu：`apt install fonts-noto-cjk`
      - CentOS/RHEL：`yum install google-noto-sans-cjk-ttc-fonts`
      - Docker：挂载一个字体目录，`-v <字体目录>:/usr/share/fonts/cjk:ro`
    - Docker 启动命令参考：`docker run -d --shm-size=1g -p 127.0.0.1:<端口>:9222 -v <字体目录>:/usr/share/fonts/cjk:ro chromedp/headless-shell --no-sandbox --window-size=1440,900`。
      这个镜像启动时不会打开任何页面，先用 `curl -X PUT '.../json/new?<url>'` 开一个。
    - 第一张截图拍完后，先看一眼中文是否正常显示。
    - 先在服务器上 `curl -m 5 <env>.web_url`，确认能访问到被测环境。
- **登录验证码不要自己识别。** 用 CDP 填好其他字段，验证码让用户输入：
  - 本机有界面：开一个可见的 Chrome 窗口，让用户直接输入。
  - 任务从 IM 下发、用户不在电脑前：截一张验证码图片，用 `botmux send --images` 发给用户；用户回复验证码后，再用 `type` 填进去。
  - 无界面的服务器：用户在自己电脑上执行 `ssh -L <端口>:127.0.0.1:<端口> <server>`，然后在本地 Chrome 打开 `chrome://inspect`，Configure 里加 `localhost:<端口>`，点 inspect 后在远端页面里输入。
- **本地 HiWork 客户端**：调 BFF 用 `cdp.mjs api`（页面里用相对 URL 调 `/api/doubaowork`，不需要 cookie）。
  - **客户端不能跑在服务器或 Docker 里**：它只出 macOS 和 Windows 安装包，Device Executor 也只在这两个平台上通过了准入。
  - agent 跑在服务器上、又要复现端侧问题时，客户端留在用户自己的 Mac 或 Windows 上，用 `--remote-debugging-port=9222` 启动，然后用户执行 `ssh -R 9222:127.0.0.1:9222 <server>` 建一条反向隧道。服务器上的 agent 用 `CDP_PORT=9222` 驱动客户端并截图。
  - 用户不方便建隧道时，在三项状态里写“复现：未复现（还缺：可远程驱动的桌面客户端）”，用接口或落库证据把后端部分查完。
- **抓网络日志**：后台运行 `net 300 $W/net.log`。日志会记录请求、状态码、SSE 和页面报错，能证明页面调了或没调哪个接口。
  - 对话流（ChatStream）是 POST 请求、前端用 fetch 读的流，日志里只会出现 REQ 和 RES 两行，不会有 SSE 行。要看流里的内容，用 `eval` 调 `GetChatSession` 读历史。
  - 浏览器中途退出时，`net` 会以非 0 退出。
- **定时截图**：后台循环里用 `date +%s` 和目标时间的 epoch 做数值比较（`-lt`）。不要用 `[ "$a" \< "$b" ]`：在 zsh 下这个条件会立刻成立。
