// Run from the checkout root. Write anonymous pairs to stdout and the key to stderr.
const vm = require('node:vm');
const fs = require('node:fs');
const {randomInt} = require('node:crypto');
const root = 'shared/optimizer/';
const read = name => fs.readFileSync(root + name, 'utf8');
const current = read('editor.js');
const library = {sources: JSON.parse(read('sources.json')), methods: JSON.parse(read('methods.json'))};
function run(script, methods) {
    const ctx = vm.createContext({});
    vm.runInContext(script, ctx);
    return raw => {
        const editor = ctx.editor({...library, raw, methods});
        return editor.special() || editor.fallback();
    };
}
const previous = process.argv[2] ? run(fs.readFileSync(process.argv[2], 'utf8'), library.methods)
                                 : run(current, []);
const candidate = run(current, library.methods);
for (const holdout of [false,true]) {
    const cases = require('./prompts.json').filter(c => !!c.holdout === holdout);
    while (cases.length) {
        const c = cases.splice(randomInt(cases.length), 1)[0];
        const pair = [previous(c.raw),candidate(c.raw)];
        const flip = randomInt(2);
        if (flip) pair.reverse();
        console.error(JSON.stringify({goal:c.goal,candidate:flip?'A':'B'}));
        console.log(JSON.stringify({holdout,raw:c.raw,goal:c.goal,A:pair[0],B:pair[1],
            review:{repeatsOpening:null, faithful:null, gain:null, supported:null, lightEdit:null, wrongEdit:null}}));
    }
}
