# script-ssh-key

Cria um usuário Linux e instala uma chave SSH pública para acesso ao servidor.

## Instalação

No servidor, como root ou com `sudo`:

```bash
curl -fsSLO https://raw.githubusercontent.com/Welington98/script-ssh-key/main/setup-ssh-user.sh
sudo bash setup-ssh-user.sh -u <usuario> -k "<chave_publica>"
```

Exemplo:

```bash
sudo bash setup-ssh-user.sh -u deploy -k "ssh-ed25519 AAAAC3Nza... deploy@notebook"
```

## Opções

| Opção | Descrição |
|---|---|
| `-u` | Nome do usuário (obrigatório) |
| `-k` | Chave pública em texto |
| `-f` | Arquivo com a chave pública (alternativa ao `-k`) |
| `-s` | Dá sudo ao usuário (com senha) |
| `-n` | Dá sudo sem senha |
| `-g` | Grupos extras, separados por vírgula (ex.: `docker,adm`) |
| `-l` | Shell do usuário (padrão: `/bin/bash`) |
| `-p` | Desativa login SSH por senha no servidor |
| `-h` | Ajuda |

## Testar o acesso

```bash
ssh <usuario>@<ip-do-servidor>
```

> Ao usar `-p`, mantenha a sessão atual aberta até confirmar que o acesso por chave funciona.
