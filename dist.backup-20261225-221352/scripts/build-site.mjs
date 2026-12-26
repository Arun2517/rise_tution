import { access, cp, mkdir, readdir, readFile, writeFile } from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const output = path.resolve(process.argv[2] ?? path.join(root, '.build-site'));
try {
  const localEnv = await readFile(path.join(root, '.env'), 'utf8');
  for (const line of localEnv.split(/\r?\n/)) {
    const match = line.match(/^\s*(?:export\s+)?([A-Za-z_][A-Za-z0-9_]*)\s*=\s*(.*?)\s*$/);
    if (!match || Object.hasOwn(process.env, match[1])) continue;
    let value = match[2];
    if ((value.startsWith('"') && value.endsWith('"')) || (value.startsWith("'") && value.endsWith("'"))) value = value.slice(1, -1);
    else value = value.replace(/\s+#.*$/, '');
    process.env[match[1]] = value;
  }
} catch (error) {
  if (error.code !== 'ENOENT') throw error;
}
const url = process.env.SUPABASE_URL?.trim();
const publicKey = process.env.SUPABASE_ANON_KEY?.trim();

if (!url || !publicKey) {
  throw new Error('Set SUPABASE_URL and SUPABASE_ANON_KEY before building.');
}
if (/YOUR_|PLACEHOLDER|REPLACE_ME/i.test(url) || /YOUR_|PLACEHOLDER|REPLACE_ME/i.test(publicKey)) {
  throw new Error('Replace the placeholder values with values from your Supabase project.');
}

let parsedUrl;
try {
  parsedUrl = new URL(url);
} catch {
  throw new Error('SUPABASE_URL must be a valid HTTPS project URL.');
}
if (parsedUrl.protocol !== 'https:' || parsedUrl.username || parsedUrl.password) {
  throw new Error('SUPABASE_URL must use HTTPS and contain no embedded credentials.');
}
if (/^(sb_secret_|service_role)/i.test(publicKey)) {
  throw new Error('A server-only Supabase key cannot be used in browser configuration.');
}
const jwtPayload = publicKey.split('.')[1];
let legacyAnonKey = false;
if (jwtPayload) {
  try {
    const payload = JSON.parse(Buffer.from(jwtPayload, 'base64url').toString('utf8'));
    if (payload.role === 'service_role') {
      throw new Error('A server-only Supabase key cannot be used in browser configuration.');
    }
    legacyAnonKey = payload.role === 'anon';
  } catch (error) {
    if (error.message.includes('server-only')) throw error;
    // Opaque publishable keys are not JWTs; Supabase validates key format at runtime.
  }
}
if (!publicKey.startsWith('sb_publishable_') && !legacyAnonKey) {
  throw new Error('SUPABASE_ANON_KEY must be a Supabase publishable key or legacy anon key.');
}

try {
  await access(output);
  throw new Error(`Output path already exists: ${output}. Choose a new path or remove the generated directory.`);
} catch (error) {
  if (error.code !== 'ENOENT') throw error;
}

const excludedNames = new Set(['.git', 'node_modules', '.build-site', 'dist', '.temp', '.branches']);
const outputRelative = path.relative(root, output);
const outputIsInsideRoot = outputRelative && !outputRelative.startsWith(`..${path.sep}`) && outputRelative !== '..' && !path.isAbsolute(outputRelative);
const outputTopLevelName = outputIsInsideRoot ? outputRelative.split(path.sep)[0] : null;
const shouldCopy = (source) => {
  const relative = path.relative(root, source);
  if (!relative) return true;
  const parts = relative.split(path.sep);
  if (parts.some((part) => excludedNames.has(part))) return false;
  if (outputIsInsideRoot && (relative === outputRelative || relative.startsWith(`${outputRelative}${path.sep}`))) return false;
  if (outputTopLevelName && parts[0] === outputTopLevelName) return false;
  const base = path.basename(source);
  if (base === '.env' || (base.startsWith('.env.') && base !== '.env.example')) return false;
  return true;
};

await mkdir(output, { recursive: true });
const entries = await readdir(root);
for (const entry of entries) {
  const source = path.join(root, entry);
  if (!shouldCopy(source)) continue;
  await cp(source, path.join(output, entry), { recursive: true, filter: shouldCopy });
}

const configPath = path.join(output, 'config.js');
let config = await readFile(configPath, 'utf8');
config = config.replace("supabaseUrl: ''", `supabaseUrl: ${JSON.stringify(url)}`);
config = config.replace("supabaseAnonKey: ''", `supabaseAnonKey: ${JSON.stringify(publicKey)}`);
if (!config.includes(`supabaseUrl: ${JSON.stringify(url)}`) || !config.includes(`supabaseAnonKey: ${JSON.stringify(publicKey)}`)) {
  throw new Error('Could not safely inject the public Supabase configuration into config.js.');
}
await writeFile(configPath, config);
console.log(`Static site prepared at ${output}`);
console.log('The configured key is public and must be a publishable/anon key.');
