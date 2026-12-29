# VTube Layers

Editor 2D de avatar para Linux com camadas PNG/GIF, articulações, rastreamento facial, fundo chroma e detecção local de fala.

## Executar no CachyOS (Fish)

```fish
./run.sh
```

Se o ambiente com uv e Python 3.12 já estiver criado:

```fish
source .venv/bin/activate.fish
python vtube_layers.py
```

Para o microfone, o sistema precisa do PortAudio. No CachyOS:

```bash
sudo pacman -S portaudio
```

## Fundo verde

Em **Fundo do canvas**, escolha Verde chroma, Cinza escuro ou Preto. O verde chroma é a opção inicial. O fundo é apenas a visualização do canvas dentro do editor; esta versão ainda não envia vídeo para OBS nem cria uma câmera virtual.

## Detecção de fala e troca automática de camadas

Abra a aba **Microfone / detecção de fala** na área inferior e inicie o microfone. A detecção é local, não grava nem transmite o áudio. Escolha o dispositivo, ajuste a sensibilidade e o tempo para manter a camada depois que a fala termina.

Em cada camada, no painel **Fala e animação da camada**, escolha também **Suavidade da troca por voz** para fazer a camada aparecer/desaparecer gradualmente, sem corte seco. Valores menores deixam a transição rápida; valores maiores fazem um fade mais longo.

Em cada camada, no painel **Fala e animação da camada**, escolha:

- **Normal**: permanece conforme a caixa de visibilidade da lista.
- **Mostrar quando falar**: fica escondida no silêncio e aparece durante a fala.
- **Ocultar quando falar**: fica visível no silêncio e some durante a fala.

Exemplo para alternar a boca: configure a camada da boca fechada como **Ocultar quando falar** e a camada da boca aberta como **Mostrar quando falar**. As duas continuam respeitando a caixa de visibilidade da lista.

Filtros disponíveis: desligado, corte de graves em 80 Hz, ou corte de graves com gate adaptativo. O gate aprende o ruído de fundo no início e tenta evitar que ventilador/ruído constante disparem a troca. Esses filtros afetam a análise de detecção de fala; não limpam uma faixa de áudio para gravação ou transmissão.

## Animações por camada

Em **Animação**, selecione Nenhuma, Pulinho, Aumentar claridade ou Pulinho + claridade. **Intensidade** controla a força do efeito. Cada camada pode ter uma animação diferente.

## Rastreamento facial por camada

Selecione uma camada e escolha **Controlar com** para definir o sinal facial: olhar X/Y de cada olho, olhar combinado X + Y, piscar de cada olho, boca, sobrancelhas, cabeça ou inclinação. Para acompanhar o olhar nas duas direções, escolha **Olhar esquerdo X + Y**, **Olhar direito X + Y** ou **Olhar ambos X + Y** e use **Aplicar como → Posição X + Y**. Para travar um eixo, escolha **Posição X** ou **Posição Y**. **Movimento horizontal** e **Movimento vertical** definem separadamente a distância máxima do olhar em cada direção. Também é possível usar os sinais individuais X/Y já existentes. Configure os limites de movimento e a estabilidade anti-tremedeira. A detecção usa os landmarks da íris do MediaPipe com `refine_landmarks=True`.

## Editor

- Importa PNG e GIF animado.
- Arrasta partes no canvas; setas movem 1 px e Shift+seta 10 px.
- Pivô amarelo arrastável e editável por coordenadas.
- Reordena camadas arrastando a lista.
- Salva as configurações em `.vtl`, incluindo fundo, animação e regras de fala.

Os arquivos de imagem são referenciados pelo caminho original; mantenha-os no mesmo local para reabrir o projeto.

## Esticar e comprimir partes (squash and stretch)

No painel **Movimento / limites**, cada camada tem os controles **Deformação** e **Intensidade do esticamento**. A deformação usa o mesmo sinal escolhido em **Controlar com**:

- **Esticar horizontal (X)**: aumenta a largura conforme o sinal vai do mínimo ao máximo.
- **Esticar vertical (Y)**: aumenta a altura conforme o sinal vai do mínimo ao máximo.
- **Elástico horizontal**: aumenta X e comprime Y proporcionalmente.
- **Elástico vertical**: aumenta Y e comprime X proporcionalmente.

Exemplo: selecione a camada da boca, escolha **Boca abrir/fechar**, depois **Esticar vertical (Y)**. A boca cresce verticalmente quando abre; ajuste a intensidade para definir o quanto ela estica. Para olhos, selecione o sinal de abrir/fechar do olho correspondente. Em sinais de abertura, o padrão é 0 = fechado e 1 = aberto; é possível inverter a direção trocando a entrada mínima e máxima. O valor fica salvo no projeto `.vtl`.

## Física secundária por camada

No painel **Física por camada**, escolha uma função para cada PNG/GIF: **Cabelo**, **Franja**, **Roupa**, **Acessório**, **Cauda** ou **Personalizada**. Cada opção aplica um ajuste inicial de elasticidade, amortecimento e limites. Você também pode escolher o movimento: balanço rotacional, atraso horizontal, atraso vertical ou uma combinação.

A física não precisa detectar o cabelo nem qualquer parte física pela câmera. Ela usa a mudança de posição, aceleração e inclinação da cabeça estimadas pelo FaceMesh para criar inércia na camada selecionada. Configure o pivô amarelo na raiz do cabelo/franja ou no ponto em que o acessório se prende ao avatar. Ao parar de se mover, a camada oscila e volta suavemente à posição de repouso.

- **Intensidade**: força geral da reação.
- **Elasticidade**: velocidade com que a camada tenta acompanhar o movimento.
- **Amortecimento**: quanto a oscilação perde força a cada balanço.
- **Limite de rotação/deslocamento**: evita que a camada se mova além do desejado.

A física usa movimento da cabeça/parte superior estimado pela webcam; esta versão ainda não faz rastreamento de tronco/corpo inteiro. Os valores são salvos em cada projeto `.vtl`.


## Conectar camadas / hierarquia

No painel **Conectar camada a outra**, escolha a camada que será o pai. Exemplo: selecione a camada **Cabelo** e escolha **Cabeça** em “Esta camada acompanha”. O cabelo passa a herdar deslocamento, rotação e escala da cabeça, então continua preso ao avatar quando a cabeça se move. A camada conectada mantém seu próprio pivô, posição relativa, deformação e física secundária: ela pode atrasar e balançar sem se desprender. É possível criar hierarquias (por exemplo, acessório ligado ao cabelo, cabelo ligado à cabeça), mas não ciclos. Ao remover uma camada-pai, as camadas filhas são soltas mantendo sua posição atual. A hierarquia é salva no arquivo `.vtl`.

## Esmagar / deformação inversa

Além de esticar, há modos **Esmagar horizontal** e **Esmagar vertical**, que comprimem o eixo escolhido conforme o sinal facial muda. Os modos **Elástico inverso horizontal/vertical** comprimem um eixo enquanto expandem o outro. Ajuste a intensidade para controlar a deformação. Exemplo: em uma camada de boca, selecione `Boca abrir/fechar` e `Esmagar vertical` para comprimir a imagem quando o sinal avança; inverta a entrada mínima/máxima para inverter quando isso acontece.

A deformação agora é aplicada **ao redor do pivô amarelo**. O ponto de pivô permanece fixo durante o esmagamento/esticamento; por exemplo, um olho comprimido verticalmente não deve mais deslizar para cima só porque sua escala Y diminuiu. Posicione o pivô no centro visual do olho para esmagar em torno desse centro.

## Suavidade independente de ida e volta

Cada camada tem **Suavidade ao mover** e **Suavidade ao voltar**, medidas em segundos. Valores menores reagem mais rapidamente; valores maiores fazem a camada acelerar e retornar de forma mais gradual. A suavidade de retorno é separada para evitar que olhos, boca, cabelo ou acessórios voltem bruscamente à posição neutra. A **Suavidade da troca por voz** também faz fade nas camadas de boca/expressão. Use `0` para resposta imediata. Os valores são armazenados por camada no `.vtl`.


### Direção fixa do esmagamento dos olhos

Nos sinais **Olho esquerdo abrir/fechar**, **Olho direito abrir/fechar** e **Ambos olhos abrir/fechar**, o valor usado pela deformação é o fechamento detectado diretamente: `0 = aberto` e `1 = fechado`. Assim, o modo **Esmagar vertical (Y diminui)** sempre reduz a altura quando o olho fecha, mesmo que um projeto antigo tenha ficado com Entrada mínima/máxima invertidas. A faixa de entrada continua controlando os outros movimentos da camada.


## Esmagar sem mover e estabilidade anti-tremedeira

Na seção **Movimento / limites**, a opção **Esmagar sem mover a camada** faz com que, durante os modos de compressão (Esmagar ou Elástico inverso), o sinal facial controle somente a deformação: ele não aplica deslocamento X/Y, rotação ou escala uniforme à camada. A camada continua acompanhando a camada-pai quando está conectada. O ponto de pivô é mantido fixo por uma transformação geométrica ancorada diretamente nas coordenadas locais do pivô. Isso evita que um olho comprimido suba ou desça, inclusive quando a camada está conectada a outra. A física secundária própria da camada também é pausada enquanto esse modo de esmagamento está ativo, para não deslocar o olho.

**Estabilidade anti-tremedeira (%)** filtra pequenas oscilações dos landmarks e aplica uma zona morta por camada antes da deformação. Valores altos deixam a imagem mais estável, mas podem atrasar um pouco a resposta; valores baixos respondem mais rápido e podem deixar passar pequenas variações da webcam. O movimento da cabeça usado pela física também recebe filtragem e zona morta para reduzir vibração quando o rosto está parado.

## Line Boil — linha viva / tremida

Cada camada PNG pode ter um ciclo próprio de Line Boil no painel **Line Boil — linha viva / tremida**:

- **Linha tremida (bordas):** cria pequenas variações locais nos contornos e linhas internas, sem deslocar a camada inteira.
- **Desenho inteiro (micro ondulação):** aplica uma variação muito sutil também no interior do desenho.
- **Quadros alternativos (1–8):** quantas versões alteradas entram entre as repetições do original. Com `1`, o ciclo é `original → variação → original`, como uma animação de dois desenhos.
- **Intensidade da linha (pixels):** controla a quantidade de deformação; comece entre `0.4` e `1.0` para um efeito discreto.
- **Velocidade (FPS):** controla a duração de cada desenho exibido. Experimente `4–8 FPS` para line boil tradicional.

O efeito gera automaticamente camadas visuais alternativas como filhas da camada original. O temporizador alterna a visibilidade da arte original e das cópias conforme o FPS. A camada-base transparente permanece como âncora de transformação, então as cópias acompanham automaticamente posição, pivô, rotação, escala, conexões, opacidade e visibilidade da camada principal, sem fazer as camadas conectadas desaparecerem. Com uma alternativa, o ciclo visual é `original visível → cópia visível → original visível`. O número de cópias, a intensidade e o FPS são regenerados ao mudar as configurações e salvos no projeto `.vtl`. É aplicado a PNG estático; arquivos GIF continuam usando a animação própria. O processamento usa OpenCV e NumPy, já incluídos em `requirements.txt`.


## Duplicar camada e variar os contornos

No topo do painel de camadas existem duas opções:

- **Duplicar camada** (`Ctrl+D`): cria uma cópia independente, exatamente sobre a original, mantendo posição, pivô, rastreamento, animações e configurações.
- **Duplicar + variar bordas** (`Ctrl+Shift+D`): cria a cópia na mesma posição, mas aplica pequenas deformações locais nos contornos e linhas. Como as duas imagens ficam sobrepostas, aparecem diferenças sutis na borda, como dois desenhos quase iguais feitos quadro a quadro no Krita.

A cópia pode ser ajustada no grupo **Cópia com variação de contorno**. Ative/desative a variação, ajuste **Intensidade da borda (px)** e use **Sortear outra variação** para gerar outro desenho de contorno. O efeito é determinístico por camada e é salvo no projeto `.vtl`, então a mesma cópia reaparece igual quando o projeto é aberto novamente. A camada original não é alterada.

A variação funciona em PNG estático. GIF pode ser duplicado normalmente, mas não recebe essa alteração estática de contorno. Para visualizar a diferença, deixe a cópia acima da original e experimente intensidades entre `0.6` e `1.5 px`.


## Pose da cabeça: frente e de lado

Ao iniciar a webcam, mantenha o rosto olhando diretamente para a câmera durante a calibração de 45 amostras. A referência usa a mediana dessas amostras para reduzir ruído. Pequenas mudanças do nariz e dos olhos ficam dentro de uma zona neutra; o indicador só muda para **De lado** quando a virada ultrapassa um limite maior, e só volta para **De frente** depois de retornar a uma faixa menor. Use **Recalibrar olhando de frente** quando a posição neutra tiver sido capturada torta.

## Rig de ossos editáveis por camada

Selecione uma camada e use **Rig / ossos da camada → Criar / editar ossos**. Se o tipo da parte ainda for **Nenhum**, o programa tenta identificá-lo pelo nome do arquivo (cabeça, olho esquerdo/direito, boca, sobrancelha, cabelo ou corpo); se não reconhecer, pergunta qual é a função da camada.

O osso aparece sobre a imagem da camada: o ponto **amarelo** é a articulação e o ponto **azul** indica a direção. Arraste os dois no canvas. A articulação amarela também define o pivô da camada. Para cabeça, a ponta azul orienta o eixo da perspectiva; para olhos, boca e sobrancelhas, ela define a direção em que a camada pode se mover. Os controles ficam no painel **Movimento / limites**, nos eixos **Perspectiva pelo osso** e **Movimento pelo osso**. Os pontos, o tipo da parte e a configuração são salvos no projeto `.vtl`. Clique em **Finalizar edição dos ossos** para ocultar os controles sem apagar o rig.


## Selecionar partes clicando no avatar

No canvas, clique diretamente na parte visível do personagem para selecionar a camada correspondente na lista e carregar suas configurações. Isso ajuda a encontrar camadas com nomes genéricos, como meshes de cabelo, olhos e acessórios. Quando várias camadas ocuparem o mesmo ponto, use **Alt + clique** repetidamente para alternar entre as camadas sobrepostas, da que está mais à frente para as que estão atrás. Áreas transparentes não bloqueiam o clique; clique em um pixel visível da parte que deseja selecionar.

Com seleção pelo canvas, **Ctrl + clique** adiciona ou remove a camada clicada da seleção múltipla. O painel mantém como ativa a última camada adicionada; ao remover a camada ativa, o foco passa para outra camada que continue selecionada. Sem Ctrl, o clique substitui a seleção. **Alt + clique** continua alternando entre camadas sobrepostas.

Para apagar o rig de uma camada, selecione-a e clique em **Remover osso** no painel **Rig / ossos da camada**. O osso deixa de existir nessa camada, os marcadores são ocultados e o pivô atual é preservado para a imagem não mudar de posição. Se a camada usava um eixo exclusivo do osso, o editor troca para um eixo equivalente sem osso.


## Trocar a imagem de uma camada

Selecione uma camada na lista e use **Trocar imagem da camada** no painel de propriedades. É possível substituir o PNG ou GIF sem recriar a camada: posição, escala, rotação, pivô, rig e configurações de rastreamento são preservados. A lista passa a mostrar o nome do novo arquivo e GIFs continuam animados.
