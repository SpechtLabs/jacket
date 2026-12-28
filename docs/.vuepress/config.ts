import { docsKitPlugin } from "@spechtlabs/docs-kit";
import { viteBundler } from "@vuepress/bundler-vite";
import { defineUserConfig } from "vuepress";
import { plumeTheme } from "vuepress-theme-plume";

import { menu } from "./sections";

const description = "Puts your own music library on an iPod classic. A Mac app, without Finder or Music.";

export default defineUserConfig({
  base: "/",
  lang: "en-US",
  title: "jacket",
  description,

  head: [
    ["meta", { name: "description", content: description }],
    ["link", { rel: "icon", type: "image/svg+xml", href: "/images/jacket.svg" }],
  ],

  bundler: viteBundler(),
  shouldPrefetch: false,

  plugins: [
    // The components and Markdown containers shared by the SpechtLabs docs
    // sites (::: terminal, ::: cast, FileTree, Contributors, Releases, ...).
    // https://github.com/SpechtLabs/docs-kit
    docsKitPlugin({
      github: {
        // Every repository listed here is fetched from the GitHub API at build
        // time, and in CI a failed fetch fails the build. A repository that
        // doesn't exist yet (the template's placeholder name) or is still
        // private would break it, so the list starts empty. Once the
        // repository is public, add "SpechtLabs/jacket" here to use the
        // VPContributors and VPReleases home page sections.
        repos: [],
      },
    }),
  ],

  theme: plumeTheme({
    docsRepo: "https://github.com/SpechtLabs/jacket",
    docsDir: "docs",
    docsBranch: "main",

    editLink: true,
    lastUpdated: false,
    contributors: false,

    blog: false,

    cache: "filesystem",
    search: { provider: "local" },

    // The same on every page. sections.ts builds it from the files.
    sidebar: { "/": menu },

    markdown: {
      collapse: true,
      mermaid: true,
      image: { figure: true, lazyload: true, size: true },
    },

    watermark: false,
  }),
});
