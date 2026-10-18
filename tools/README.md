# 开发工具

这些文件不会进入发布包。

## 渲染调度器

正常启动游戏时不创建 `RenderScheduler`。需要测试手动渲染循环时，显式运行工具场景：

```text
godot --path <项目> --disable-render-loop --disable-vsync --render-thread separate \
  res://tools/render_scheduler_main.tscn \
  -- --render-loop=manual --draw-fps=60 --logic-fps=1000
```

可选参数：

- `--render-loop=manual|thread`
- `--draw-fps=<数值>`
- `--logic-fps=<数值>`
- `--render-stats=0|1`
- `--keep-vsync=0|1`
- `--allow-headless=0|1`

调度器自测：

```text
godot --headless --path <项目> --script res://tools/test_render_scheduler.gd
```
