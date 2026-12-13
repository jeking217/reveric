# 分镜问题记录

画布作品的问题记录挂在 `production/clips` 的条目上，路径是 `production/issues`：

- Read `production/issues` 列出全部问题，按提交先后排列；每条含 `clip_id`、`content`、`status`、`result`、时间戳，可按 `status`、`clip_id` 过滤。
- 读单条用 `production/issues/{issue_id}`；登记新问题用 Create `production/issues`，写入 `clip_id` 与 `content`。

<inline-ref type="reference" skill="剧本工具使用规范" section="回写处理状态">references/issues.md</inline-ref>

<inline-ref type="reference" skill="剧本工具使用规范" section="与片段、生成的关系">references/issues.md</inline-ref>
