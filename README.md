# turbo-mint

Deixa o Linux Mint 22.3 mais leve em notebook antigo. Feito para um
Compaq Presario CQ-21 (i3-5005U, 4 GB de RAM, HD mecânico).

## Usar
Com o notebook na tomada, abra o Terminal e rode:

    wget -qO- https://raw.githubusercontent.com/gabriel-pelinsari/turbo-mint/main/install.sh | bash

Ele pede a senha, faz uma ou duas perguntas e roda sozinho. Pode levar mais de uma hora.
Depois de reiniciar:

    turbo resultado

## Comandos
| Comando           | O que faz                                          |
|-------------------|----------------------------------------------------|
| `turbo tudo`      | Aplica tudo (pode repetir)                         |
| `turbo resultado` | Confere os ajustes e compara antes e depois        |
| `turbo atualizar` | Baixa a versão nova do repositório e reaplica      |
| `turbo xfce`      | Instala o Xfce ao lado do Cinnamon                 |
| `turbo desfazer`  | Remove os ajustes (pacotes e atualizações ficam)   |

## O que muda
- Ponto de restauração no Timeshift, só na primeira vez.
- Atualização dos pacotes do sistema.
- zswap com lz4 e swappiness 45. Cria 4 GB de swap se não houver nenhum.
- Agendador BFQ para o HD.
- Pacotes `i965-va-driver`, `vainfo` e `preload`.
- Firefox: uBlock Origin e enhanced-h264ify (YouTube até 1080p).
- Animações do Cinnamon desligadas e alguns programas fora da inicialização.

## Segurança
O script usa sudo. Só o dono deve poder escrever neste repositório.

## Limite
Trocar o HD por um SSD continua sendo o maior ganho possível nesta máquina.
