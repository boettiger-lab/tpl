# Trust for Public Land Explorer

[![DOI](https://zenodo.org/badge/DOI/10.5281/zenodo.18500623.svg)](https://doi.org/10.5281/zenodo.18500623)

Configuration for the **TPL — Protected Lands Explorer**, a conservation decision-support map app with a natural-language data agent. **Live:** <https://tpl.nrp-nautilus.io>

The map, chat, and agent code live in the [GLEN](https://github.com/SchmidtDSE/glen) library (loaded from CDN); this repo only carries the configuration — `index.html`, `layers-input.json`, `system-prompt.md`, and `k8s/`. See [AGENTS.md](AGENTS.md) to configure or deploy.

A companion page, the **TPL Projects Explorer** at <https://tpl.nrp-nautilus.io/projects/>, summarises TPL projects in a state, county or drawn area with fixed SQL and no LLM. See [projects/README.md](projects/README.md).

To cite, use the DOI above. BSD 2-Clause.
