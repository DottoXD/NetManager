import type { PrismTheme } from "prism-react-renderer";
import type { Config } from "@docusaurus/types";
import type * as Preset from "@docusaurus/preset-classic";

const material3CodeTheme: PrismTheme = {
  plain: {
    color: "var(--md-sys-color-on-surface)",
    backgroundColor: "var(--md-sys-color-surface-container-low)",
  },
  styles: [
    {
      types: ["comment", "prolog", "doctype", "cdata"],
      style: {
        color: "var(--md-sys-color-on-surface-variant)",
        fontStyle: "italic",
      },
    },
    {
      types: ["punctuation"],
      style: { color: "var(--md-sys-color-on-surface-variant)" },
    },
    {
      types: ["property", "tag", "boolean", "number", "constant", "symbol"],
      style: { color: "var(--md-sys-color-tertiary)" },
    },
    {
      types: ["string", "char", "builtin", "inserted", "selector", "attr-name"],
      style: { color: "var(--md-sys-color-secondary)" },
    },
    { types: ["deleted"], style: { color: "var(--md-sys-color-error)" } },
    {
      types: ["operator", "entity", "url"],
      style: { color: "var(--md-sys-color-on-surface)" },
    },
    {
      types: [
        "keyword",
        "atrule",
        "attr-value",
        "function",
        "class-name",
        "regex",
        "variable",
      ],
      style: { color: "var(--md-sys-color-primary)" },
    },
    { types: ["important", "bold"], style: { fontWeight: "bold" } },
    { types: ["italic"], style: { fontStyle: "italic" } },
  ],
};

const config: Config = {
  title: "NetManager",
  tagline:
    "A Material UI mobile network monitoring app built with ease-of-use and speed in mind.",
  favicon: "img/favicon.ico",
  headTags: [
    {
      tagName: "link",
      attributes: {
        rel: "preload",
        href: "/fonts/GoogleSansFlex.woff2",
        as: "font",
        type: "font/woff2",
        crossorigin: "anonymous",
      },
    },
  ],
  future: {
    v4: true,
    faster: {
      swcJsLoader: true,
      swcJsMinimizer: true,
      swcHtmlMinimizer: true,
      lightningCssMinimizer: true,
      rspackBundler: true,
      rspackPersistentCache: true,
      ssgWorkerThreads: true,
      mdxCrossCompilerCache: true,
    },
  },
  url: "https://netmanager.dotto.pw",
  baseUrl: "/",
  trailingSlash: false,
  organizationName: "DottoXD",
  projectName: "NetManager",
  onBrokenLinks: "throw",
  onBrokenMarkdownLinks: "throw",
  i18n: { defaultLocale: "en", locales: ["en"] },
  presets: [
    [
      "classic",
      {
        docs: {
          sidebarPath: "./sidebars.ts",
          editUrl: "https://github.com/DottoXD/NetManager/tree/main/website/",
        },
        blog: {
          path: "news",
          blogTitle: "NetManager updates",
          blogDescription:
            "App news, documentation changes, and project notes from NetManager.",
          blogSidebarTitle: "Latest updates",
          routeBasePath: "news",
          showReadingTime: true,
          feedOptions: { type: ["rss", "atom"], xslt: true },
          editUrl:
            "https://github.com/DottoXD/NetManager/tree/main/website/news/",
          onInlineTags: "warn",
          onInlineAuthors: "warn",
          onUntruncatedBlogPosts: "warn",
        },
        theme: { customCss: "./src/css/custom.css" },
      } satisfies Preset.Options,
    ],
  ],
  themeConfig: {
    image: "img/docusaurus-social-card.jpg",
    colorMode: { respectPrefersColorScheme: true, disableSwitch: false },
    navbar: {
      title: "NetManager",
      logo: {
        alt: "NetManager logo",
        src: "img/logo.webp",
        srcDark: "img/logoDark.webp",
      },
      items: [
        {
          type: "docSidebar",
          sidebarId: "docsSidebar",
          position: "left",
          label: "Documentation",
        },
        { to: "/news", label: "Updates", position: "left" },
        {
          to: "/docs/getting-started/install",
          label: "Getting started",
          position: "left",
          className: "navbar-link-mobile-only",
        },
        {
          to: "/docs/guides/live-network-data",
          label: "Live network data",
          position: "left",
          className: "navbar-link-mobile-only",
        },
        {
          to: "/docs/guides/drive-tests",
          label: "Drive tests",
          position: "left",
          className: "navbar-link-mobile-only",
        },
        {
          to: "/docs/reference/troubleshooting",
          label: "Troubleshooting",
          position: "left",
          className: "navbar-link-mobile-only",
        },
        {
          href: "https://github.com/DottoXD/NetManager/releases",
          label: "Download",
          position: "right",
        },
        {
          href: "https://github.com/DottoXD/NetManager",
          label: "GitHub",
          position: "right",
          className: "navbar-link-mobile-only",
        },
      ],
    },
    footer: {
      style: "light",
      links: [
        {
          title: "Learn",
          items: [
            { label: "Documentation", to: "/docs/intro" },
            {
              label: "Install NetManager",
              to: "/docs/getting-started/install",
            },
            { label: "Troubleshooting", to: "/docs/reference/troubleshooting" },
            { label: "Updates", to: "/news" },
          ],
        },
        {
          title: "Project",
          items: [
            {
              label: "Releases",
              href: "https://github.com/DottoXD/NetManager/releases",
            },
            {
              label: "Source code",
              href: "https://github.com/DottoXD/NetManager",
            },
            {
              label: "Report an issue",
              href: "https://github.com/DottoXD/NetManager/issues",
            },
          ],
        },
        {
          title: "Policies",
          items: [
            {
              label: "Privacy policy",
              href: "https://github.com/DottoXD/NetManager/blob/main/PRIVACY.md",
            },
            {
              label: "License (GPL-3.0+)",
              href: "https://github.com/DottoXD/NetManager/blob/main/LICENSE",
            },
          ],
        },
      ],
      copyright: `Copyright © ${new Date().getFullYear()} NetManager. Released under GPL-3.0-or-later.`,
    },
    prism: { theme: material3CodeTheme, darkTheme: material3CodeTheme },
  } satisfies Preset.ThemeConfig,
};

export default config;
