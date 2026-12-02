# Senpwai website

The Astro site served at [senpwai.com](https://senpwai.com). It is built and
deployed by `.github/workflows/deploy-pages.yml`, which also adds the signed
update feeds (see [docs/releasing](../docs/releasing/README.md)).

```sh
npm install
npm run dev      # localhost:4321
npm run build    # ./dist/
npm run preview
```

Analytics events and reports are described in [ANALYTICS.md](ANALYTICS.md).
