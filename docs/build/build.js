const fs = require('fs');
const L = require('./lib');
const { d, P, table, img, NAVY, GREY } = L;
const { Document, Packer, Paragraph, TextRun, AlignmentType, LevelFormat, TableOfContents, Header, Footer, PageNumber, BorderStyle, HeadingLevel } = d;

const font = 'Arial';
const cover = [
  new Paragraph({ spacing: { before: 1800, after: 120 }, children: [new TextRun({ text: 'HomeLab Server', font, size: 64, bold: true, color: NAVY })] }),
  new Paragraph({ spacing: { after: 120 }, children: [new TextRun({ text: 'Raspberry Pi 3 Model B', font, size: 36, color: '2A9D8F' })] }),
  new Paragraph({ spacing: { after: 600 }, border: { bottom: { style: BorderStyle.SINGLE, size: 12, color: NAVY, space: 8 } }, children: [new TextRun({ text: 'Build, configuration and security documentation', font, size: 28, color: GREY })] }),
  ...img('' + __dirname + '/../diagrams/00-hardware-illustration.png' + '', 'Generic illustration of the hardware used.', 560, 340),
  new Paragraph({ spacing: { before: 600, after: 60 }, children: [new TextRun({ text: 'Repository: ', bold: true }), new TextRun('Digao791/Raspberry-Server')] }),
  new Paragraph({ spacing: { after: 60 }, children: [new TextRun({ text: 'Owner: ', bold: true }), new TextRun('Rodrigo')] }),
  new Paragraph({ spacing: { after: 60 }, children: [new TextRun({ text: 'Version: ', bold: true }), new TextRun('1.3 · 13 December 2026')] }),
  new Paragraph({ spacing: { after: 60 }, children: [new TextRun({ text: 'Language: ', bold: true }), new TextRun('English')] }),
];

const TOCITEMS = [
 ['1','Technical Data Sheet'],['2','Purpose and Overview'],['3','Hardware and Peripherals'],['4','Operating System Installation'],
 ['5','Storage Layout and Mounting'],['6','Docker: Installation and Service Configuration'],['7','SSH Access with Public-Key Authentication'],
 ['8','HTTPS with an Own Certificate Authority'],['9','Firewall and Port Control'],['10','System Hardening'],['11','Home-System Application'],
 ['12','Automated Deployment with Tailscale'],['13','Publishing Projects Under Their Own Name'],['14','Persistence After Reboot and Validation'],['15','Maintenance and Known Issues'],['A','Appendix: Command Reference']];
const TOC = TOCITEMS.map(([n,t]) => new Paragraph({ spacing: { after: 100 }, border: { bottom: { style: BorderStyle.DOTTED, size: 4, color: 'C9D3DD', space: 4 } }, children: [new TextRun({ text: n + '   ', bold: true, color: NAVY, size: 24 }), new TextRun({ text: t, size: 24 })] }));
const front = [
  new Paragraph({ pageBreakBefore: true, spacing: { after: 200 }, children: [new TextRun({ text: 'About this document', font, size: 32, bold: true, color: NAVY })] }),
  P('This document explains how the HomeLab server was built and configured, step by step: what each component is, why it was chosen, how it was configured and which commands were used. It is written so that the server could be rebuilt from scratch by following it.'),
  P('**Sources.** All values come from the Raspberry Pi itself, collected on 11 December 2026 with two read-only scripts (`scripts/collect-pi-config.sh` and a second script for configuration files and shell history), from the owner\'s notes on the certificate authority and SSH key setup, and from the `Digao791/Home-Server` repository. Nothing was assumed: where a value could not be read, the document says so.'),
  P('**Redactions.** This repository is public. Network identifiers are replaced by placeholders: `<LAN_SUBNET>` (private IPv4 range of the home LAN), `<IPV6_PREFIX>` (ISP IPv6 prefix), `<WIFI_SSID>`, `<PI_TAILNET_IP>`, UUIDs and PARTUUIDs. No passwords, private keys or tokens appear anywhere.'),
  P('**Images.** Hardware pictures are generic illustrations. All diagrams were drawn for this document.'),
  table(['Version', 'Date', 'Change'], [['1.0', '11 Dec 2026', 'First complete edition (replaces the earlier Portuguese Markdown notes).'], ['1.1', '11 Dec 2026', 'Deploy only pulls images; new Section 13 on publishing projects under their own name.'], ['1.2', '11 Dec 2026', 'Section 13.10: scripts/add-project.sh.'], ['1.3', '13 Dec 2026', 'Home-System labels: only homesystem.protected, exclusive to the Home-System; naming rule for projects; Docker outage caused by a dirty NTFS volume and its recovery.']], [15, 20, 65]),
  new Paragraph({ pageBreakBefore: true, spacing: { after: 200 }, children: [new TextRun({ text: 'Contents', font, size: 32, bold: true, color: NAVY })] }),
  ...TOC,
];

const body = [
  ...require('./content1')(), ...require('./content2')(), ...require('./content3')(),
  ...require('./content4')(), ...require('./content5')(),
];

const doc = new Document({
  creator: 'HomeLab', title: 'HomeLab Server - Raspberry Pi 3B Documentation',
  features: { updateFields: true },
  styles: {
    default: { document: { run: { font, size: 21 } } },
    paragraphStyles: [
      { id: 'Heading1', name: 'Heading 1', basedOn: 'Normal', next: 'Normal', quickFormat: true, run: { font, size: 34, bold: true, color: NAVY }, paragraph: { spacing: { before: 0, after: 200 }, keepNext: true, outlineLevel: 0, border: { bottom: { style: BorderStyle.SINGLE, size: 8, color: '2A9D8F', space: 6 } } } },
      { id: 'Heading2', name: 'Heading 2', basedOn: 'Normal', next: 'Normal', quickFormat: true, run: { font, size: 26, bold: true, color: NAVY }, paragraph: { spacing: { before: 280, after: 120 }, keepNext: true, outlineLevel: 1 } },
      { id: 'Heading3', name: 'Heading 3', basedOn: 'Normal', next: 'Normal', quickFormat: true, run: { font, size: 22, bold: true, color: '2A9D8F' }, paragraph: { spacing: { before: 200, after: 80 }, keepNext: true, outlineLevel: 2 } },
    ],
  },
  numbering: {
    config: [
      { reference: 'bullets', levels: [{ level: 0, format: LevelFormat.BULLET, text: '•', alignment: AlignmentType.LEFT, style: { paragraph: { indent: { left: 540, hanging: 270 } } } }] },
      { reference: 'steps', levels: [{ level: 0, format: LevelFormat.DECIMAL, text: '%1.', alignment: AlignmentType.LEFT, style: { paragraph: { indent: { left: 540, hanging: 360 } } } }] },
    ],
  },
  sections: [
    { properties: { page: { size: { width: 11906, height: 16838 }, margin: { top: 1440, bottom: 1440, left: 1440, right: 1440 } } }, children: [...cover, ...front] },
    {
      properties: { page: { size: { width: 11906, height: 16838 }, margin: { top: 1440, bottom: 1440, left: 1440, right: 1440 } } },
      headers: { default: new Header({ children: [new Paragraph({ alignment: AlignmentType.RIGHT, children: [new TextRun({ text: 'HomeLab Server · Raspberry Pi 3B', size: 16, color: GREY })] })] }) },
      footers: { default: new Footer({ children: [new Paragraph({ alignment: AlignmentType.CENTER, children: [new TextRun({ children: ['Page ', PageNumber.CURRENT, ' of ', PageNumber.TOTAL_PAGES], size: 16, color: GREY })] })] }) },
      children: body,
    },
  ],
});
Packer.toBuffer(doc).then((b) => { fs.writeFileSync(process.argv[2], b); console.log('written', process.argv[2]); });
