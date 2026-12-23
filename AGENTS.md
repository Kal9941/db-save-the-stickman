# AGENTS.md

This project keeps its rules, state and lessons for coding agents in [`.agents/`](.agents/AGENTS.md). This file only points there: never add a rule here.

- **Main session, before the first task:** run the `init-project-context` skill (pt-BR projects: `inicia-contexto-projeto`). No skills in your tool → read `.agents/AGENTS.md`, `.agents/ROADMAP.md` and `.agents/PROJECT_CONTEXT.md` down to the line `<!-- end-hot -->` (or `<!-- fim-quente -->`), and nothing below it.
- **Later:** open a section below that line only when the Reading map of its file says so.
- **Subagent:** do not run the startup. Follow the task you were given and open only the sections it cites.
