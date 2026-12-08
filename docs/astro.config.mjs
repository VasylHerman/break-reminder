// @ts-check
import starlight from '@astrojs/starlight';
import { defineConfig } from 'astro/config';

// Published to GitHub Pages as a project site: https://vasylherman.github.io/break-reminder/
export default defineConfig({
    site: 'https://vasylherman.github.io',
    base: '/break-reminder',
    integrations: [
        starlight({
            title: 'Break Reminder',
            description:
                'A tiny macOS menu bar app that counts how long you have worked and reminds you to take a break.',
            social: [
                { icon: 'github', label: 'GitHub', href: 'https://github.com/VasylHerman/break-reminder' },
            ],
            editLink: { baseUrl: 'https://github.com/VasylHerman/break-reminder/edit/main/docs/' },
            lastUpdated: true,
            head: [
                { tag: 'meta', attrs: { property: 'og:image', content: 'https://vasylherman.github.io/break-reminder/og.png' } },
            ],
            sidebar: [
                'install',
                'how-it-works',
                'why-breaks-work',
                'compare',
                'appearance',
                'settings',
                'walking-pad',
                'privacy',
                'troubleshooting',
                'changelog',
            ],
        }),
    ],
});
