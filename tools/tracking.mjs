import fs from 'node:fs';
import http from 'node:http';
import { fileURLToPath } from 'node:url';
import path from 'node:path';

const root = fileURLToPath(new URL('../', import.meta.url));
const statusFile = path.join(root, 'project_status.json');
const matrixFile = path.join(root, 'docs', 'requirements_traceability.json');
const allowed = ['Pending', 'In Progress', 'Testing', 'Failed', 'Blocked', 'Completed'];
const quality = ['Flutter Analyze', 'Unit Tests', 'Integration Tests', 'Widget Tests', 'Performance', 'Windows Build', 'PostgreSQL', 'Backend API', 'Synchronization', 'Installers'];
const [command, ...args] = process.argv.slice(2);
const read = file => JSON.parse(fs.readFileSync(file, 'utf8'));
const write = (file, value) => {
  const temp = file + '.' + process.pid + '.tmp';
  fs.writeFileSync(temp, JSON.stringify(value, null, 2) + '\n');
  fs.renameSync(temp, file);
};
const now = () => new Date().toISOString();
if (command === 'init') {
  const lines = fs.readFileSync(path.join(root, 'docs', 'requirements.md'), 'utf8').split(/\r?\n/);
  let section = '00', module = null, heading = '', subsection = '';
  const modules = [], requirements = [], counters = new Map();
  for (const [index, raw] of lines.entries()) {
    const line = raw.trim();
    if (!line || line === '---') continue;
    const chapter = /^# (\d+)\. (.+)$/.exec(line);
    const feature = /^## Module (\d+) — (.+)$/.exec(line);
    if (chapter) { section = chapter[1].padStart(2, '0'); module = null; heading = chapter[2]; subsection = ''; continue; }
    if (feature) {
      module = feature[1]; heading = feature[2]; subsection = '';
      modules.push({ id: module, name: heading, percent: 0, status: 'Pending' });
      continue;
    }
    if (/^#{2,} /.test(line)) { subsection = line.replace(/^#+ /, ''); continue; }
    if (line.startsWith('#')) continue;
    const key = module ? 'M' + module : 'S' + section;
    const count = (counters.get(key) ?? 0) + 1;
    counters.set(key, count);
    requirements.push({
      id: key + '-' + String(count).padStart(3, '0'), section, module, heading, subsection,
      sourceLine: index + 1, text: line, status: 'Pending', code: [], tests: [], evidence: ''
    });
  }
  if (modules.length !== 30) throw Error('The specification must contain 30 modules');
  write(matrixFile, requirements);
  const tasks = [
    ['P00-ENV', 'فحص البيئة والبرنامج المرجعي والمشاريع السابقة', 1],
    ['P00-DASH', 'لوحة المتابعة وسجل الحالة', 1],
    ['P00-TRACE', 'المتطلبات ومصفوفة التتبع وخطة الاختبار', 1],
    ['P00-GIT', 'مستودع مستقل وحفظ خط أساس في Git', 1],
    ['P00-SDK', 'التحقق من Flutter وDart وأدوات Windows', 1],
    ['P01-DB', 'PostgreSQL معزول وترحيلات وصلاحيات وأدلة تحقق', 3],
    ['P01-API', 'Backend آمن ومصادقة وصلاحيات وتدقيق واختبارات', 5],
    ['P01-CACHE', 'Drift ومخزن محلي آمن وأساس المزامنة', 3],
    ['P02-UI', 'الواجهة الأساسية والترجمة والتخطيطات واختباراتها', 5],
    ['P08-INFRA', 'الخدمات والأمن والترخيص والتشغيل عبر الشبكة', 5],
    ['P09-QA', 'اختبارات القبول والأداء والأمان والتثبيت', 7],
    ['P10-RELEASE', 'البناء والنشر والمثبتات والتوثيق والتسليم', 7],
    ...modules.map(m => ['M' + m.id, m.name, 2, m.id]),
  ].map(([id, label, weight, module]) => ({id, label, module, weight, status: 'Pending', evidence: ''}));
  write(statusFile, {
    version: '0.1.0-dev.0', updatedAt: now(), phase: 'Phase 00', current: 'تهيئة المشروع',
    percent: 0, modules, tasks, checks: Object.fromEntries(quality.map(k => [k, {status:'Pending', evidence:''}])),
    files: {created: [], modified: []}, log: [{at: now(), text: 'إنشاء سجل المشروع ومصفوفة التتبع', status: 'Completed'}]
  });
} else if (command === 'update') {
  const update = read(path.resolve(args[0]));
  const state = read(statusFile);
  const requirements = read(matrixFile);
  const valid = (status, evidence) => {
    if (!allowed.includes(status) || (['Failed','Blocked','Completed'].includes(status) && !evidence?.trim())) {
      throw Error('Unknown status or missing evidence: ' + status);
    }
  };
  for (const [id, status, evidence] of update.tasks ?? []) {
    valid(status, evidence);
    const task = state.tasks.find(t => t.id === id);
    if (!task || task.module) throw Error('Unknown task or module gate is managed by the requirements matrix: ' + id);
    Object.assign(task, {status, evidence});
  }
  for (const [name, status, evidence] of update.checks ?? []) {
    valid(status, evidence);
    if (!(name in state.checks)) throw Error('Unknown check: ' + name);
    state.checks[name] = {status, evidence};
  }
  for (const entry of update.requirements ?? []) {
    valid(entry.status, entry.evidence);
    const requirement = requirements.find(r => r.id === entry.id);
    if (!requirement) throw Error('Unknown requirement: ' + entry.id);
    Object.assign(requirement, entry);
  }
  for (const module of state.modules) {
    const items = requirements.filter(r => r.module === module.id);
    const count = items.filter(r => r.status === 'Completed').length;
    module.percent = Math.floor(100 * count / items.length);
    module.status = count === items.length ? 'Testing'
      : ['Failed','Blocked','Testing','In Progress'].find(s => items.some(r => r.status === s))
      ?? (count ? 'In Progress' : 'Pending');
    const gate = state.tasks.find(t => t.module === module.id);
    const acceptance = update.moduleAcceptance?.[module.id];
    if (acceptance) {
      if (count !== items.length) throw Error('Incomplete module: ' + module.id);
      valid('Completed', acceptance);
      Object.assign(gate, {status:'Completed', evidence:acceptance});
    }
    if (count !== items.length || gate.status !== 'Completed') {
      Object.assign(gate, {status:module.status, evidence:count ? `${count} / ${items.length} بند تتبّع مكتمل` : ''});
    }
    if (count === items.length && gate.status === 'Completed') module.status = 'Completed';
  }
  const totalWeight = state.tasks.reduce((sum, task) => sum + task.weight, 0);
  const earnedWeight = state.tasks.reduce((sum, task) => {
    if (!task.module) return sum + (task.status === 'Completed' ? task.weight : 0);
    const items = requirements.filter(item => item.module === task.module);
    if (items.length === 0) return sum;
    const complete = items.filter(item => item.status === 'Completed').length;
    const requirementShare = 0.9 * complete / items.length;
    const acceptanceShare = task.status === 'Completed' ? 0.1 : 0;
    return sum + task.weight * (requirementShare + acceptanceShare);
  }, 0);
  state.percent = Math.floor(100 * earnedWeight / totalWeight);
  if (state.percent === 100 && Object.values(state.checks).some(c => c.status !== 'Completed')) state.percent = 99;
  for (const key of ['phase','current','version']) if (key in update) state[key] = update[key];
  for (const key of ['created','modified']) {
    state.files[key] = [...new Set([...state.files[key], ...(update.files?.[key] ?? [])])].sort();
  }
  if (update.log) {
    const [status, text] = update.log;
    valid(status, text);
    state.log.push({at:now(), text, status});
  }
  state.updatedAt = now();
  if (update.requirements?.length) write(matrixFile, requirements);
  write(statusFile, state);
} else if (command === 'serve') {
  const resources = {
    '/': ['development_dashboard.html', 'text/html; charset=utf-8'],
    '/development_dashboard.html': ['development_dashboard.html', 'text/html; charset=utf-8'],
    '/project_status.json': ['project_status.json', 'application/json; charset=utf-8']
  };
  http.createServer((req, res) => {
    const moduleRoute = /^\/modules\/(\d{2})\.json$/.exec(req.url);
    if (moduleRoute && ['GET','HEAD'].includes(req.method)) {
      try {
        const items = read(matrixFile).filter(r => r.module === moduleRoute[1]);
        if (!items.length) { res.writeHead(404).end(); return; }
        const details = items.map(({id,text,status,evidence}) => ({id,text,status,evidence}));
        res.writeHead(200, {'Content-Type':'application/json; charset=utf-8','Cache-Control':'no-store',
          'X-Content-Type-Options':'nosniff'});
        res.end(req.method === 'HEAD' ? undefined : JSON.stringify(details));
      } catch { res.writeHead(503).end(); }
      return;
    }
    const resource = Object.hasOwn(resources, req.url) ? resources[req.url] : null;
    if (!resource || !['GET','HEAD'].includes(req.method)) { res.writeHead(404).end(); return; }
    try {
      const content = fs.readFileSync(path.join(root, resource[0]));
      res.writeHead(200, {'Content-Type':resource[1], 'Cache-Control':'no-store',
        'X-Content-Type-Options':'nosniff', 'Referrer-Policy':'no-referrer',
        'Content-Security-Policy':"default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; connect-src 'self'; base-uri 'none'; frame-ancestors 'none'"});
      res.end(req.method === 'HEAD' ? undefined : content);
    } catch { res.writeHead(503).end(); }
  }).listen(Number(args[0] ?? 8787), '127.0.0.1', () => console.log('Tracker listening on loopback'));
} else {
  throw Error('Use init, update <file>, or serve [port]');
}
