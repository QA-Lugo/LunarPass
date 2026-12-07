#!/usr/bin/env node
/**
 * Lunar Pass — wizard de instalação do pacote acadêmico.
 *
 * Conduz a instalação completa no terminal: valida pré-requisitos, coleta os
 * dados do projeto Supabase do aluno, orquestra o Supabase CLI (login, link,
 * config push, migrations, seeds, edge function) e gera a pasta `app/` a
 * partir de `app-template/`. O wizard grava a configuração pública em
 * `app/config/supabase.json`; o servidor a lê em runtime e a injeta no browser
 * via SSR. Nenhum arquivo compilado é modificado.
 *
 * Uso:
 *   yarn setup                  instalação/atualização interativa
 *   yarn setup --app-only       só regenera app/ usando a configuração atual
 *                               (sem tocar no projeto Supabase)
 *   yarn setup --reset          restauração destrutiva do banco remoto
 *
 * Modo não interativo (automação e testes):
 *   node setup.mjs --yes --project-ref <ref> --url <url> --key <key> [--seed]
 *   node setup.mjs --app-only --yes            (usa app/config/supabase.json)
 *   node setup.mjs --reset --yes --confirm-ref <ref>
 *
 * Sem dependências além dos módulos nativos do Node.
 */

import { spawnSync } from "node:child_process";
import { cpSync, existsSync, mkdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { createInterface } from "node:readline/promises";
import { fileURLToPath } from "node:url";
import process from "node:process";

// ---------------------------------------------------------------------------
// Constantes
// ---------------------------------------------------------------------------

const ROOT = dirname(fileURLToPath(import.meta.url));
const APP_TEMPLATE_DIR = join(ROOT, "app-template");
const APP_DIR = join(ROOT, "app");
const APP_CONFIG_FILE = join(APP_DIR, "config", "supabase.json");
const PROJECT_REF_FILE = join(ROOT, "supabase", ".temp", "project-ref");

const MIN_NODE = [20, 6];
const START_COMMAND = "yarn start";
const APP_URL = "http://localhost:3000";
const DEMO_EMAIL = "buzz@lunarpass.dev";
const DEMO_PASSWORD = "pwd123";

const RE_PROJECT_REF = /^[a-z]{20}$/;
const RE_SUPABASE_URL = /^https:\/\/([a-z]{20})\.supabase\.co$/;
const RE_PUBLISHABLE_KEY = /^sb_publishable_[A-Za-z0-9_-]{10,}$/;

// ---------------------------------------------------------------------------
// Saída no terminal
// ---------------------------------------------------------------------------

const useColor = process.stdout.isTTY && !process.env.NO_COLOR;
const paint = (code, text) => (useColor ? `\u001B[${code}m${text}\u001B[0m` : text);
const bold = (t) => paint("1", t);
const green = (t) => paint("32", t);
const yellow = (t) => paint("33", t);
const red = (t) => paint("31", t);
const dim = (t) => paint("2", t);

function banner(title) {
  console.log("");
  console.log(bold(`━━━ ${title}`));
}

function ok(message) {
  console.log(`${green("✔")} ${message}`);
}

function warn(message) {
  console.log(`${yellow("▲")} ${message}`);
}

function fail(message, hint) {
  console.error(`${red("✖")} ${message}`);
  if (hint) console.error(`  ${dim(hint)}`);
  process.exit(1);
}

function maskKey(key) {
  return key.length > 22 ? `${key.slice(0, 22)}…` : "sb_publishable_…";
}

// ---------------------------------------------------------------------------
// Argumentos
// ---------------------------------------------------------------------------

function parseArgs(argv) {
  const args = {
    reset: false,
    appOnly: false,
    yes: false,
    seed: undefined,
    projectRef: undefined,
    url: undefined,
    key: undefined,
    confirmRef: undefined,
    help: false,
  };
  const queue = [...argv];
  while (queue.length > 0) {
    const arg = queue.shift();
    switch (arg) {
      case "--reset":
        args.reset = true;
        break;
      case "--app-only":
        args.appOnly = true;
        break;
      case "--yes":
      case "-y":
        args.yes = true;
        break;
      case "--seed":
        args.seed = true;
        break;
      case "--no-seed":
        args.seed = false;
        break;
      case "--project-ref":
        args.projectRef = queue.shift();
        break;
      case "--url":
        args.url = queue.shift();
        break;
      case "--key":
        args.key = queue.shift();
        break;
      case "--confirm-ref":
        args.confirmRef = queue.shift();
        break;
      case "--help":
      case "-h":
        args.help = true;
        break;
      default:
        fail(`Argumento desconhecido: ${arg}`, "Use --help para ver as opções disponíveis.");
    }
  }
  return args;
}

const HELP_TEXT = `
Lunar Pass — wizard de instalação

  yarn setup                 instalação/atualização interativa completa
  yarn setup --app-only      regenera app/ usando a configuração atual
  yarn setup --reset         restauração destrutiva do banco remoto

Opções para automação (modo não interativo):
  --yes, -y                  não faz perguntas; exige flags ou configuração atual
  --project-ref <ref>        project ref do Supabase (20 letras minúsculas)
  --url <url>                https://<ref>.supabase.co
  --key <key>                publishable key (sb_publishable_...)
  --seed | --no-seed         força executar (ou não) os seeds no db push
  --confirm-ref <ref>        confirmação obrigatória do --reset com --yes
`;

// ---------------------------------------------------------------------------
// Validação de entradas
// ---------------------------------------------------------------------------

function validateProjectRef(value) {
  if (!RE_PROJECT_REF.test(value)) {
    return "O project ref tem exatamente 20 letras minúsculas (veja em Project Settings → General).";
  }
  return null;
}

function validateUrl(value) {
  if (/^sb_secret_/.test(value) || /^sb_publishable_/.test(value)) {
    return "Isso parece uma chave, não uma URL. A URL tem o formato https://<ref>.supabase.co.";
  }
  if (!RE_SUPABASE_URL.test(value)) {
    return "A URL deve ser exatamente https://<ref>.supabase.co (com HTTPS, sem barra final).";
  }
  return null;
}

function validateKey(value) {
  if (/^sb_secret_/.test(value)) {
    return "Essa é uma chave SECRETA (sb_secret_...). Nunca a use aqui — o wizard precisa da publishable key.";
  }
  if (/^eyJ/.test(value)) {
    return "Essa parece uma chave JWT legada. Use a publishable key (sb_publishable_...), em Project Settings → API Keys.";
  }
  if (!RE_PUBLISHABLE_KEY.test(value)) {
    return "A publishable key começa com sb_publishable_ (veja em Project Settings → API Keys).";
  }
  return null;
}

// ---------------------------------------------------------------------------
// Configuração pública da aplicação
// ---------------------------------------------------------------------------

function readAppConfig() {
  if (!existsSync(APP_CONFIG_FILE)) return {};
  try {
    const value = JSON.parse(readFileSync(APP_CONFIG_FILE, "utf8"));
    return {
      url: typeof value.supabaseUrl === "string" ? value.supabaseUrl : undefined,
      key:
        typeof value.supabasePublishableKey === "string" ? value.supabasePublishableKey : undefined,
    };
  } catch {
    warn("A configuração atual de app/config/supabase.json é inválida e será recriada.");
    return {};
  }
}

function writeAppConfig(url, key) {
  mkdirSync(dirname(APP_CONFIG_FILE), { recursive: true });
  writeFileSync(
    APP_CONFIG_FILE,
    `${JSON.stringify({ supabaseUrl: url, supabasePublishableKey: key }, null, 2)}\n`,
    "utf8",
  );
}

// ---------------------------------------------------------------------------
// Subprocessos (Supabase CLI via Yarn)
// ---------------------------------------------------------------------------

function yarnCommand(cliArgs) {
  // Em Windows o Yarn é um .cmd e precisa de shell; os argumentos são todos
  // fixos ou validados por regex estrita, então a composição é segura.
  if (process.platform === "win32") {
    return {
      command: ["supabase", ...cliArgs].reduce((acc, a) => `${acc} ${a}`, "yarn").trim(),
      options: { shell: true },
    };
  }
  return { command: "yarn", args: ["supabase", ...cliArgs], options: {} };
}

function runSupabase(cliArgs, { interactive = true } = {}) {
  const { command, args, options } = yarnCommand(cliArgs);
  const result = spawnSync(command, args, {
    cwd: ROOT,
    stdio: interactive ? "inherit" : "pipe",
    encoding: "utf8",
    ...options,
  });
  if (result.error) {
    fail(
      `Não consegui executar o Supabase CLI: ${result.error.message}`,
      "Rode `yarn install --immutable` na pasta do pacote e tente novamente.",
    );
  }
  return result;
}

function supabaseSucceeds(cliArgs) {
  return runSupabase(cliArgs, { interactive: false }).status === 0;
}

// ---------------------------------------------------------------------------
// Pré-checagens
// ---------------------------------------------------------------------------

function preflight({ appOnly }) {
  banner("Pré-checagens");

  const [nodeMajor, nodeMinor] = process.versions.node.split(".").map(Number);
  if (nodeMajor < MIN_NODE[0] || (nodeMajor === MIN_NODE[0] && nodeMinor < MIN_NODE[1])) {
    fail(
      `Node ${process.versions.node} é antigo demais — o pacote exige Node ${MIN_NODE.join(".")}+.`,
      "Instale a versão LTS atual em https://nodejs.org e rode o wizard novamente.",
    );
  }
  ok(`Node ${process.versions.node}`);

  if (!existsSync(APP_TEMPLATE_DIR) || !existsSync(join(APP_TEMPLATE_DIR, "server", "index.mjs"))) {
    fail(
      "Pasta app-template/ não encontrada ou incompleta.",
      "Extraia o ZIP novamente — o wizard precisa do template intocado para gerar a aplicação.",
    );
  }
  ok("Template da aplicação presente (app-template/)");

  if (!appOnly) {
    if (!existsSync(join(ROOT, "supabase", "config.toml"))) {
      fail("Pasta supabase/ não encontrada.", "Extraia o ZIP completo antes de rodar o wizard.");
    }
    const probe = runSupabase(["--version"], { interactive: false });
    if (probe.status !== 0) {
      fail(
        "Supabase CLI indisponível.",
        "Rode `corepack enable` e depois `yarn install --immutable` na pasta do pacote.",
      );
    }
    ok(`Supabase CLI ${String(probe.stdout).trim()}`);
  }
}

// ---------------------------------------------------------------------------
// Coleta de dados
// ---------------------------------------------------------------------------

async function ask(rl, question, { defaultValue, validate }) {
  for (;;) {
    const suffix = defaultValue ? dim(` [${defaultValue}]`) : "";
    const answer = (await rl.question(`${question}${suffix}: `)).trim() || defaultValue || "";
    const error = answer ? validate(answer) : "Este campo é obrigatório.";
    if (!error) return answer;
    warn(error);
  }
}

async function confirm(rl, question, { defaultYes, yes }) {
  if (yes) return true;
  const hint = defaultYes ? "[S/n]" : "[s/N]";
  const answer = (await rl.question(`${question} ${hint} `)).trim().toLowerCase();
  if (answer === "") return defaultYes;
  return answer === "s" || answer === "sim" || answer === "y" || answer === "yes";
}

function resolveNonInteractiveInputs(args) {
  const currentConfig = readAppConfig();
  const url = args.url ?? currentConfig.url;
  const key = args.key ?? currentConfig.key;
  const refFromUrl = url?.match(RE_SUPABASE_URL)?.[1];
  const projectRef = args.projectRef ?? refFromUrl;

  if (!url || !key || (!args.appOnly && !projectRef)) {
    fail(
      "Modo não interativo sem dados suficientes.",
      "Informe --url e --key (e --project-ref para o fluxo completo), ou gere app/config/supabase.json.",
    );
  }
  for (const [value, validate] of [
    [projectRef ?? refFromUrl, validateProjectRef],
    [url, validateUrl],
    [key, validateKey],
  ]) {
    const error = value ? validate(value) : null;
    if (error) fail(error);
  }
  if (projectRef && refFromUrl && projectRef !== refFromUrl) {
    fail(`O project ref (${projectRef}) não bate com a URL informada (${refFromUrl}).`);
  }
  return { projectRef: projectRef ?? refFromUrl, url, key };
}

async function collectInputs(rl, args) {
  if (args.yes) return resolveNonInteractiveInputs(args);

  banner("Dados do projeto Supabase");
  console.log(
    dim(
      "Encontre estes valores no dashboard do SEU projeto: Project Settings → General e → API Keys.",
    ),
  );

  const currentConfig = readAppConfig();
  const url = await ask(rl, "URL do projeto (https://<ref>.supabase.co)", {
    defaultValue: args.url ?? currentConfig.url,
    validate: validateUrl,
  });
  const refFromUrl = url.match(RE_SUPABASE_URL)[1];

  let projectRef = refFromUrl;
  if (!args.appOnly) {
    projectRef = await ask(rl, "Project ref", {
      defaultValue: args.projectRef ?? refFromUrl,
      validate: (value) =>
        validateProjectRef(value) ??
        (value !== refFromUrl ? `O ref não bate com a URL informada (${refFromUrl}).` : null),
    });
  }

  const key = await ask(rl, "Publishable key (sb_publishable_...)", {
    defaultValue: args.key ?? currentConfig.key,
    validate: validateKey,
  });

  return { projectRef, url, key };
}

// ---------------------------------------------------------------------------
// Etapas Supabase
// ---------------------------------------------------------------------------

function linkedProjectRef() {
  try {
    return readFileSync(PROJECT_REF_FILE, "utf8").trim() || null;
  } catch {
    return null;
  }
}

function stepLogin() {
  banner("Autenticação no Supabase");
  if (supabaseSucceeds(["projects", "list"])) {
    ok("Sessão já autenticada — login dispensado.");
    return;
  }
  console.log("Vou abrir o navegador para você entrar na SUA conta Supabase.");
  const result = runSupabase(["login"]);
  if (result.status !== 0) {
    fail("Login no Supabase falhou.", "Verifique sua conexão e rode o wizard novamente.");
  }
  ok("Login concluído.");
}

function stepLink(projectRef) {
  banner("Vínculo com o projeto remoto");
  if (linkedProjectRef() === projectRef) {
    ok(`Projeto já vinculado (${projectRef}).`);
    return;
  }
  const result = runSupabase(["link", "--project-ref", projectRef]);
  if (result.status !== 0) {
    fail(
      "Não consegui vincular o projeto.",
      "Confira se o project ref pertence à sua conta e rode o wizard novamente.",
    );
  }
  if (linkedProjectRef() !== projectRef) {
    fail("O vínculo terminou apontando para outro projeto — abortando por segurança.");
  }
  ok(`Projeto ${projectRef} vinculado.`);
}

function stepConfigPush() {
  banner("Configuração remota de Auth");
  const result = runSupabase(["config", "push", "--yes"]);
  if (result.status !== 0) {
    fail(
      "`supabase config push` falhou.",
      "Revise a saída acima; o wizard pode ser reexecutado do zero com segurança.",
    );
  }
  ok("Configurações aplicadas ao projeto remoto (provider de e-mail habilitado).");
}

async function stepDatabase(rl, args) {
  banner("Banco de dados (migrations)");
  console.log(dim("Prévia do que será aplicado (nada é modificado ainda):"));
  const dryRun = runSupabase(["db", "push", "--dry-run"]);
  if (dryRun.status !== 0) {
    fail("`supabase db push --dry-run` falhou.", "Revise a saída acima antes de tentar novamente.");
  }

  const proceed = await confirm(rl, "Aplicar as migrations acima no projeto remoto?", {
    defaultYes: true,
    yes: args.yes,
  });
  if (!proceed)
    fail("Instalação interrompida a pedido do usuário. Nenhuma migration foi aplicada.");

  let includeSeed;
  if (args.seed !== undefined) {
    includeSeed = args.seed;
  } else {
    includeSeed = await confirm(
      rl,
      "Executar também os seeds (catálogo de missões + usuário de demonstração)?\n  Recomendado na primeira instalação; em atualizações, os seeds redefinem a senha de demonstração.",
      { defaultYes: !linkedSeedsLikelyApplied(), yes: args.yes },
    );
  }

  const pushArgs = includeSeed ? ["db", "push", "--include-seed"] : ["db", "push"];
  const push = runSupabase(pushArgs);
  if (push.status !== 0) {
    fail(
      "`supabase db push` falhou.",
      "Corrija o problema indicado acima e rode o wizard novamente — ele retoma deste ponto.",
    );
  }
  ok(includeSeed ? "Migrations e seeds aplicados." : "Migrations aplicadas (sem seeds).");
}

// Heurística de primeira instalação: se o remoto ainda não tem nenhuma
// migration aplicada, a lista remota vem vazia. Falha da heurística apenas
// altera o default da pergunta — nunca executa nada sozinha.
function linkedSeedsLikelyApplied() {
  const result = runSupabase(["migration", "list", "--linked"], { interactive: false });
  if (result.status !== 0) return false;
  return /\d{14}\s*\|\s*\d{14}/.test(String(result.stdout));
}

function stepFunctions() {
  banner("Edge Function (pagamento simulado)");
  const result = runSupabase([
    "functions",
    "deploy",
    "stripe-payment",
    "--use-api",
    "--no-verify-jwt",
  ]);
  if (result.status !== 0) {
    fail("Deploy da Edge Function falhou.", "Rode o wizard novamente — ele retoma deste ponto.");
  }
  ok("Edge Function stripe-payment implantada.");
}

// ---------------------------------------------------------------------------
// Geração de app/ a partir de app-template/
// ---------------------------------------------------------------------------

// O servidor lê app/config/supabase.json em runtime e injeta os valores
// públicos no browser via SSR. O conteúdo originado do template permanece
// byte-idêntico, mantendo válidos os tamanhos e ETags embutidos pelo Nitro.
function stepGenerateApp(url, key) {
  banner("Geração da aplicação (app/)");

  rmSync(APP_DIR, { recursive: true, force: true });
  mkdirSync(dirname(APP_DIR), { recursive: true });
  cpSync(APP_TEMPLATE_DIR, APP_DIR, { recursive: true });

  if (!existsSync(join(APP_DIR, "server", "index.mjs"))) {
    fail(
      "A cópia do template ficou incompleta (app/server/index.mjs ausente).",
      "Verifique espaço em disco e permissões, ou extraia o ZIP novamente.",
    );
  }
  writeAppConfig(url, key);
  ok(`Aplicação gerada e configurada (URL ${url}, key ${maskKey(key)}).`);
}

// ---------------------------------------------------------------------------
// Reset destrutivo
// ---------------------------------------------------------------------------

async function runReset(rl, args) {
  banner("RESTAURAÇÃO DESTRUTIVA DO AMBIENTE");
  const ref = linkedProjectRef();
  if (!ref) {
    fail("Nenhum projeto vinculado.", "Rode `yarn setup` (instalação) antes de usar --reset.");
  }
  console.log(red(bold("Este procedimento APAGA o banco remoto do projeto vinculado:")));
  console.log(`  • projeto: ${bold(ref)}`);
  console.log("  • todas as reservas, usuários e alterações serão perdidas;");
  console.log("  • migrations e seeds serão reaplicados do zero.");
  console.log("");

  if (args.yes) {
    if (args.confirmRef !== ref) {
      fail(
        "Com --yes, o reset exige --confirm-ref com o project ref vinculado.",
        `Ex.: node setup.mjs --reset --yes --confirm-ref ${ref}`,
      );
    }
  } else {
    const typed = (await rl.question(`Digite o project ref (${dim(ref)}) para confirmar: `)).trim();
    if (typed !== ref) fail("Confirmação incorreta — nada foi executado.");
  }

  const result = runSupabase(["db", "reset", "--linked", "--yes"]);
  if (result.status !== 0) {
    fail("`supabase db reset --linked` falhou.", "Revise a saída acima e tente novamente.");
  }
  ok("Banco restaurado ao estado inicial (migrations + seeds).");
  printFinale();
}

// ---------------------------------------------------------------------------
// Encerramento
// ---------------------------------------------------------------------------

function printFinale() {
  banner("Tudo pronto! 🚀");
  console.log(`Inicie a aplicação com:\n\n  ${bold(START_COMMAND)}\n`);
  console.log(`Depois acesse ${bold(APP_URL)} (defina PORT para usar outra porta).`);
  console.log("");
  console.log(
    `Mission Control (conta de demonstração): ${bold(DEMO_EMAIL)} / ${bold(DEMO_PASSWORD)}`,
  );
  console.log(
    yellow("Troque essa senha após o primeiro acesso — ela é pública no material da disciplina."),
  );
}

// ---------------------------------------------------------------------------
// Main
// ---------------------------------------------------------------------------

async function main() {
  const args = parseArgs(process.argv.slice(2));
  if (args.help) {
    console.log(HELP_TEXT);
    return;
  }
  if (args.reset && args.appOnly) fail("--reset e --app-only são mutuamente exclusivos.");

  console.log(bold("\nLunar Pass — instalação do ambiente acadêmico"));
  console.log(
    dim("Pressione Ctrl+C a qualquer momento para abortar; o wizard pode ser reexecutado."),
  );

  const rl = createInterface({ input: process.stdin, output: process.stdout });
  try {
    if (args.reset) {
      preflight({ appOnly: false });
      await runReset(rl, args);
      return;
    }

    preflight({ appOnly: args.appOnly });
    const { projectRef, url, key } = await collectInputs(rl, args);

    // A aplicação é gerada antes das operações remotas para que uma eventual
    // retomada reutilize os valores já validados sem pedir tudo novamente.
    stepGenerateApp(url, key);

    if (!args.appOnly) {
      stepLogin();
      stepLink(projectRef);
      stepConfigPush();
      await stepDatabase(rl, args);
      stepFunctions();
    }

    printFinale();
  } finally {
    rl.close();
  }
}

main().catch((error) => {
  fail(`Erro inesperado: ${error?.message ?? error}`);
});
