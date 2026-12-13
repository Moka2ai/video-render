# خط التصيير السحابي عبر GitHub Actions — Cloud Render Pipeline

## ملخص بالعربية

هذا النظام ينقل تصيير الفيديوهات القادمة من جهاز Muse المحلي (معالج مشترك،
بلا كرت شاشة) إلى أجهزة GitHub Actions المجانية، ويقسّم الفيديو إلى أجزاء
تُصيَّر **بالتوازي** على عدة أجهزة في الوقت نفسه ثم تُدمج تلقائيًا.

- **كيف يعمل:** نجهّز مجلد مشروع فيه `job.json` والأصول (مقاطع، صوت، كود
  المشهد)، وندفعه إلى مستودع تصيير خاص على GitHub. عند الدفع يبدأ التصيير
  تلقائيًا: تخطيط الأجزاء ← تصيير متوازٍ ← دمج وتركيب الصوت ← تنزيل
  الفيديو النهائي.
- **السرعة المتوقعة:** فيديو ثلاثي الأبعاد بطول دقيقة كان يأخذ هنا نحو
  ساعة أو أكثر؛ بتقسيمه إلى 10 أجزاء متوازية على أجهزة بأربعة أنوية يُتوقع
  أن ينتهي في نحو **5–15 دقيقة** شاملاً وقت التجهيز. مونتاج ffmpeg القصير
  (فونك 14 ثانية) أسرع أصلاً، وفائدته الأساسية تحرير جهازي المحلي.
- **مجاني فقط:** أجهزة قياسية مجانية حصرًا، دون أي اشتراك أو GPU مدفوع.
  لا كرت شاشة فيها (التصيير ثلاثي الأبعاد برمجي SwiftShader لكنه متوازٍ)،
  كل مهمة بحد أقصى 6 ساعات، والملف الواحد في المستودع أقل من 100MB.
- **الحذف بعد التسليم (شرط يحيى):** كل مهمة تُدفع على فرع مؤقت
  `render/...` لا على الرئيسي، والملفات الناتجة تنتهي صلاحيتها بعد يوم
  واحد كحد أقصى، وبمجرد تنزيل الفيديو النهائي والتحقق منه محليًا يحذف
  النظام تلقائيًا من GitHub: الملفات الناتجة، وسجل التشغيل، والفرع المؤقت
  بأصوله. تنبيه صادق: حذف الفرع لا يمحو نسخ الملفات من تاريخ Git فورًا —
  قد تبقى كائنات غير مرتبطة على خوادم GitHub حتى تنظيفها الدوري، وفي
  المستودع العام قد ينسخها آخرون قبل الحذف. لذلك الأصول الحساسة في
  مستودع **خاص** فقط.
- **الخصوصية:** نوصي بمستودع **خاص** لأصول يحيى رغم دقائقه المجانية الأقل
  (2,000 دقيقة لينكس شهريًا، تكفي عشرات الفيديوهات)، لأن المستودع العام
  يجعل الأصول والكود مكشوفة للجميع. العام يعطي أجهزة أقوى (4 أنوية/16GB)
  ودقائق غير محدودة، ويصلح فقط لأصول لا حساسية فيها.
- **الحالة:** كل شيء جاهز محليًا ومختبَر. الخطوة الوحيدة المتبقية: ربط حساب
  GitHub الخاص بيحيى، إنشاء مستودع التصيير، وملء `config.json`.

---

## How it works (technical)

```
project/ (job.json + assets)
   │  submit_job.py: package -> jobs/current/ -> git push
   ▼
GitHub Actions (render.yml)
   plan    scripts/plan_segments.py  -> matrix of frame-aligned segments
   render  matrix, up to 20 parallel runners, scripts/render_segment.sh
           - ffmpeg jobs: project build script (SEG_* env) or input slice
           - threejs jobs: node capture entry, headless Chromium/SwiftShader
   merge   scripts/merge_segments.sh -> concat (stream-copy, re-encode
           fallback) + mux audio (optional loudnorm -14 LUFS)
   ▼
artifact "<job-name>-final" (1-day retention) -> gh run download
   -> ffprobe verify -> DELETE artifacts + run + temp branch (automatic)
```

Triggers: push of `jobs/**/job.json` on a temporary `render/**` branch
(assets never land on `main`), or manual `workflow_dispatch` with
`job_path` + optional segment-count override. Dependencies are cached
(apt archives, npm, pip, Playwright Chromium). Free standard runners
only — no paid GPU, no subscription, ever.

### Job spec (`job.json`, see `examples/`)

| Field | Meaning |
|---|---|
| `name`, `type` (`ffmpeg`/`threejs`), `duration` | required |
| `fps`, `width`, `height` | output format (defaults 24, 1080×1920) |
| `segments` or `segment_seconds` | parallelism (default: one per 10s, max 20) |
| `ffmpeg.script` | project build script honouring `SEG_INDEX/SEG_START/SEG_END/SEG_OUT` |
| `ffmpeg.input` + `ffmpeg.filter` | simple slice-and-filter alternative |
| `threejs.dir`, `threejs.entry` | capture script honouring frame-range env vars |
| `audio.file`, `audio.mode` (`merge`/`segment`), `audio.loudnorm` | mux at merge (default) or per segment |
| `encode.crf`, `encode.preset`, `output` | final encode settings |

All paths in `job.json` are repo-relative (e.g. `jobs/current/assets/...`)
because the packager copies the project to `jobs/current/`.

### Three.js adapter contract

The existing `blocky-town-no-wifi/three/capture.mjs` renders a whole video
in one process. For cloud rendering it needs a small patch: read
`SEG_START_FRAME`, `SEG_END_FRAME`, `SEG_OUT` from the environment, render
only frames `[start, end)`, encode video-only to `$SEG_OUT`, and use the
Playwright-bundled Chromium (`chromium.launch()` without `executablePath`)
instead of the local `chrome-linux64/`. Audio is mixed separately and muxed
at merge time (`audio.mode: "merge"`), so segments stay video-only and
concat by stream-copy. Fonts: the workflow installs Noto fonts; reference
them by family name rather than `/usr/share/fonts/...` paths where possible.

### Limits and tradeoffs

- **Runners:** free standard runners only. Public repo: 4 vCPU / 16 GB,
  unlimited minutes. Private repo: 2 vCPU / 8 GB, 2,000 free Linux
  minutes/month (then ~$0.006/min). **Recommendation: private repo** for
  Yahia's assets — 2,000 minutes is roughly 30–60 typical renders, and his
  footage/character art stays private. Public only for non-sensitive jobs.
- **No GPU** on free runners (GPU runners need a paid Team plan). Three.js
  runs on SwiftShader software rendering; parallelism is the speedup.
- **6-hour cap** per job (workflow sets `timeout-minutes: 350`); matrix
  segments keep each job far below that. Max 20 concurrent jobs on free.
- **Artifacts:** segment and final artifacts kept **1 day** (GitHub's
  minimum). `submit_job.py` downloads and ffprobe-verifies the final mp4,
  then deletes artifacts + run + temp branch immediately; if download or
  verification fails, nothing is deleted and it prints the `--cleanup`
  command to run later. Artifact storage on free private repos is limited
  (500 MB) — short retention keeps it clear.
- **Repo file limit:** 100 MB per file (hard), ~1 GB repo soft limit.
  `submit_job.py` warns above 90 MB and excludes `node_modules`,
  `chrome-linux64`, logs and outputs when packaging.
- **Expected speedup:** local 65s 3D render ≈ 60–100 min on the shared
  local CPU. 10 parallel 4-core runners ≈ 5–15 min wall clock including
  setup/cache restore. Short ffmpeg edits gain less (setup overhead ~1–2
  min) but free the local machine.

### Deletion after delivery — what is and isn't guaranteed

Per Yahia's requirement, once the final video is downloaded and verified
locally (and delivered to him in chat), everything on GitHub is removed:

1. All artifacts of the run (`DELETE /actions/artifacts/{id}`).
2. The workflow run itself (`DELETE /actions/runs/{id}`) — logs included.
3. The temporary `render/<job>-<timestamp>` branch, remote and local —
   so job assets leave the repo's visible history.

Caveats, honestly: deleting a branch does not instantly purge git blobs.
Unreachable objects can persist on GitHub's servers until periodic GC,
and anyone who fetched a **public** repo before deletion keeps a copy.
Mitigations, in order of preference:

- **Private repo** for anything sensitive (recommended default): blobs
  are never world-readable, and unreachable-object retention is then only
  a GitHub-internal copy.
- **Ephemeral asset transfer** (future option if needed): keep assets out
  of git entirely — the workflow downloads a job bundle from a short-lived
  signed URL at render time, so nothing but code ever enters the repo.
  Not implemented yet; temp-branch + private repo covers current needs.
- Short artifact retention (1 day) bounds exposure even if cleanup is
  interrupted; `submit_job.py --cleanup <run_id> --branch <branch>`
  finishes the job manually.

### Security notes

- No tokens in this folder: `config.json` holds only `owner/repo` and a
  local path; `git`/`gh` use their own authenticated session. `config.json`
  is gitignored.
- Workflow permissions are `contents: read`; it never writes to the repo.
- Only push assets Yahia owns/has rights to; in a public repo everything
  pushed is world-readable, including job history.
- This is legitimate CI usage (rendering our own projects), not RDP/abuse
  of Actions; keep job sizes reasonable to stay within fair use.

## Setup once GitHub is connected

1. Create the render repo (recommended: **private**, e.g. `video-render`).
2. `gh repo clone OWNER/video-render ~/workspace/cloud-render/repo`
3. `cp config.example.json config.json` and fill in `repo`.
4. `python3 submit_job.py --init` then commit+push the scaffold.
5. First real job: `python3 submit_job.py <project_dir>` — packages,
   pushes on a temp branch, waits, downloads + verifies the final mp4 to
   `downloads/`, then deletes artifacts/run/branch from GitHub.
6. Smoke test first with a tiny ffmpeg job before a full 3D render.

Local validation without GitHub: `python3 submit_job.py <project> --dry-run`.
