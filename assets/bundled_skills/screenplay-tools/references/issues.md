# 分镜问题记录

界面预览里的「问题记录」在此读写：用户标注一条问题即入库，处理后回写状态与结论。剧本作品的路径是 `/issues`，画布作品是 `/production/issues`；两者都挂在制作条目（分镜）上，不替代提示词修改或重新生成。

## 读取问题记录

- Read `/issues`：当前作品全部问题，按提交先后排列；每条含 `clip_id`、`clip_title`、`scene_id`、`episode_id`、`content`、`status`、`result`、`created_at`、`updated_at`。
- 过滤：`/issues?status=pending`、`?clip_id=…`、`?scene_id=…`、`?episode_id=…`，可组合。`status` 取 `pending`、`processing`、`resolved`、`failed`。
- 单条读 `/issues/{issue_id}`；只取一个字段时读 `/issues/{issue_id}/content` 等字段路径。

## 回写处理状态

- Create `/issues`：`{"clip_id":"…","content":"问题原文"}`。默认 `pending`；智能体自查发现、用户尚未登记的问题也可以这样记录。
- Write `/issues/{issue_id}`：改 `status`、`result` 或 `content`。接手处理置 `processing`；处理完置 `resolved`，改不动或缺少依据置 `failed`，两种情况都在 `result` 写清改了什么、还差什么。整段修订问题原文才写 `content`。
- **只改片段不等于问题已处理**：改完提示词、台词或配置后回写状态，界面才不再显示待处理。
- 同一问题不要重复处理；同一片段已有进行中的生成任务时，生成命令会拒绝再次提交。

## 与片段、生成的关系

问题记录只说明「哪里不对」，修改仍走 `/clips/{clip_id}`（`prompt`、`dialogue`、`inputs`、`provider_id` 等），重新出片用 `Run production generate-video`、`generate-image` 或 `generate-audio`。字段契约见 `/_schema/issues`，处理方法见「剧本制片」的问题处理附件。
