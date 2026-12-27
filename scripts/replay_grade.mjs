// Run outside the candidate directory. No reference implementation imported.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
const [task, file] = process.argv.slice(2);
const api = task === 'provider' ? 'makePiApi' : task === 'theme' ? 'makeUi' : 'makeCtx';
const source = readFileSync(file, 'utf8') + `\nexport { ${api} as probe };`;
const {createHostState, probe} = await import('data:text/javascript;base64,' + Buffer.from(source).toString('base64'));
const state = createHostState();
if (task === 'provider') {
  const pi = probe(state, 'ext');
  pi.registerProvider({name: 'old', models: ['m']});
  assert.equal(state.providers.get('old').models[0].id, 'm');
  assert.throws(() => pi.registerProvider('', {}));
  assert.throws(() => pi.registerProvider('bad', {oauth: {}}));
  pi.registerProvider('new', Object.freeze({name: 'other', models: ['a'], streaming: false}));
  assert.equal(state.providers.get('new').streaming, false);
  assert.equal(state.providers.get('new').models[0].id, 'a');
  assert(!state.providers.has('other'));
} else if (task === 'theme') {
  const ui = probe(state, 'ext');
  assert.deepEqual(ui.getAllThemes(), [{name:'jackal', colors:{}}]);
  state.ctxStatic = {theme_names:['stale'], theme:{names:['night', 'day']}};
  assert.deepEqual(ui.getAllThemes(), ['night','day'].map(name => ({name, colors:{}})));
  state.ctxStatic.theme.names = [];
  assert.equal(ui.getAllThemes()[0].name, 'jackal');
} else {
  const manager = () => probe(state, {}, {}).sessionManager;
  assert.deepEqual(manager().getBranch(), []);
  const entries = [{id:'a'}, {id:'b',parentId:'a'}, {id:'c',parentId:'a'}];
  state.sessionSnapshot = {entries, leaf_id:'b', labels:{b:'chosen'}};
  const m = manager();
  assert.deepEqual(m.getBranch().map(e=>e.id), ['a','b']);
  assert.equal(m.getLeafEntry().id, 'b');
  assert.equal(m.getLeafId(), 'b');
  assert.equal(m.getLabel('b'), 'chosen');
  state.sessionSnapshot = {entries:[{id:'x',parentId:'x'}],leaf_id:'x'};
  assert.deepEqual(manager().getBranch().map(e=>e.id), ['x']);
}
