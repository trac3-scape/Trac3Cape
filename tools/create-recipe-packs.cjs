const fs = require('node:fs');
const path = require('node:path');
const {zip, walk} = require('./archive.cjs');
const root = path.resolve(__dirname, '..');
const recipes = JSON.parse(fs.readFileSync(path.join(root, 'src', 'recipes.json'), 'utf8'));
const directory = path.join(root, 'src', 'RecipePacks');
fs.mkdirSync(directory, {recursive: true});
for (const recipe of recipes) {
  if (!/^[a-z0-9-]+$/.test(recipe.id)) throw new Error('Invalid recipe ID');
  const pack = {schemaVersion: 2, name: recipe.title, module: recipe.modules[0], recipeID: recipe.id, warning: recipe.warning};
  fs.writeFileSync(path.join(directory, `${recipe.id}.json`), JSON.stringify(pack, null, 2) + '\n');
}
zip(walk(directory, 'RecipePacks'), path.join(root, 'output', 'Trac3Cape-recipe-packs.zip'));
console.log(`Generated ${recipes.length} device-adaptive recipe packs.`);
