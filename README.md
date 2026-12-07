# Lunar Pass — Ambiente Acadêmico

Este pacote contém a aplicação **Lunar Pass compilada** e tudo o que você
precisa para rodá-la localmente, conectada a um projeto **Supabase seu**.
A instalação inteira é conduzida por um wizard no terminal.

> O código-fonte da aplicação não faz parte da disciplina e não está incluído.

## Pré-requisitos

- **Node.js 20.6 ou superior** (LTS atual recomendada) — <https://nodejs.org>
- **Conta gratuita no Supabase** — <https://supabase.com>
- Acesso à internet durante a instalação.

Você **não** precisa de Docker, Vite, TypeScript nem de instalar o Yarn
manualmente (o Corepack, que acompanha o Node, resolve isso).

## Instalação

### 1. Crie seu projeto no Supabase

1. Entre em <https://supabase.com> e crie uma conta (ou faça login).
2. Crie um **novo projeto** (qualquer nome; guarde a senha do banco em local seguro — o wizard nunca a pede).
3. Anote, em _Project Settings_:
   - **General → Project ID (ref)** — 20 letras minúsculas;
   - **API Keys → Project URL** — `https://<ref>.supabase.co`;
   - **API Keys → Publishable key** — começa com `sb_publishable_`.

### 2. Prepare a pasta do pacote

Extraia o ZIP, abra um terminal na pasta extraída e rode:

```bash
corepack enable
yarn install --immutable
```

### 3. Rode o wizard

```bash
yarn setup
```

O wizard vai:

1. verificar o seu ambiente;
2. perguntar a URL, o project ref e a publishable key do seu projeto;
3. abrir o navegador para você entrar na sua conta Supabase;
4. vincular a pasta ao seu projeto e aplicar as configurações de autenticação;
5. mostrar uma prévia das migrations e, com a sua confirmação, criar o banco
   (estrutura + dados iniciais + usuário de demonstração);
6. implantar a função de pagamento simulado;
7. gerar a aplicação configurada na pasta `app/`.

Se algo falhar no meio do caminho, corrija o que a mensagem indicar e rode
`yarn setup` de novo — ele retoma do ponto certo, sem duplicar nada.

### 4. Inicie a aplicação

```bash
yarn start
```

Acesse **<http://localhost:3000>** (defina a variável `PORT` para usar outra porta).

> Sempre inicie com `yarn start`. O launcher lê a configuração pública gerada
> em `app/config/supabase.json` antes de importar o servidor, que então a
> repassa ao navegador antes de carregar a aplicação.

Login do **Mission Control** (conta de demonstração):

- e-mail: `buzz@lunarpass.dev`
- senha: `pwd123`

> Essa credencial é pública no material da disciplina — troque a senha após o
> primeiro acesso.

## Uso no dia a dia

Só um comando: `yarn start`. O wizard volta a ser necessário apenas quando você
receber uma atualização do pacote (rode `yarn setup` novamente) ou quiser
apontar para outro projeto Supabase.

## Recuperação do ambiente

Se o banco ficar em um estado quebrado durante os exercícios, é possível
restaurá-lo ao estado inicial. **Atenção: apaga todas as reservas, usuários e
alterações feitas no banco.**

```bash
yarn setup --reset
```

O wizard pede que você digite o project ref para confirmar antes de executar.

## Solução de problemas

| Sintoma                                     | O que fazer                                                                                  |
| ------------------------------------------- | -------------------------------------------------------------------------------------------- |
| `corepack: command not found`               | Atualize o Node para a versão 20+ (o Corepack vem junto).                                    |
| Wizard reclama da chave                     | Confira se copiou a **publishable key** (`sb_publishable_...`), não a secreta.               |
| `email_provider_disabled` no login          | Rode `yarn setup` novamente para reaplicar a configuração de Auth no projeto.                |
| Erro pedindo plano pago para Vector Buckets | Extraia o pacote mais recente e rode `yarn setup`; o Lunar Pass não usa esse recurso.        |
| Página em branco ou erro de conexão         | Rode `yarn setup --app-only` para recriar `app/` e `app/config/supabase.json`.               |
| Quero recomeçar do zero                     | Apague a pasta, extraia o ZIP de novo e rode o wizard — seus dados remotos não são afetados. |

## Apêndice — o que o wizard executa por baixo

Para fins didáticos, estes são os comandos equivalentes ao passo a passo do
wizard (todos executados na pasta do pacote):

```bash
yarn supabase login
yarn supabase link --project-ref <ref>
yarn supabase config push
yarn supabase db push --dry-run
yarn supabase db push --include-seed
yarn supabase functions deploy stripe-payment --use-api --no-verify-jwt
node setup.mjs --app-only        # regenera app/ a partir do template
```

A aplicação compilada não tem as chaves embutidas. O wizard grava URL e
publishable key em `app/config/supabase.json`; o servidor lê esse arquivo na
inicialização e repassa os valores públicos ao navegador. Nenhum asset
compilado é modificado depois do build.

Em atualizações, o `db push` roda **sem** `--include-seed` para preservar seus
dados (os seeds redefinem a senha da conta de demonstração).
