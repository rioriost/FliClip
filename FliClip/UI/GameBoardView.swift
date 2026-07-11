import AVFoundation
import SwiftUI

struct GamePlayView: View {
    @ObservedObject var engine: MemoryGameEngine
    var dealID: UUID
    var awardFlight: AwardFlight?
    var onlineStatus: String?
    var resultShareText: String?
    var disabled: Bool
    var onTapCard: (GameCard) -> Void
    var onClose: () -> Void

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                BoardBackground()

                VStack(spacing: 0) {
                    BoardTopBar(
                        players: engine.players,
                        currentPlayerIndex: engine.currentPlayerIndex,
                        message: engine.message,
                        onlineStatus: onlineStatus,
                        onClose: onClose
                    )
                    .padding(.horizontal, 14)
                    .padding(.top, proxy.safeAreaInsets.top + 6)

                    Spacer(minLength: 8)

                    DealingCardGrid(
                        cards: engine.cards,
                        dealID: dealID,
                        disabled: disabled,
                        onTap: onTapCard
                    )
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)

                    Spacer(minLength: 8)
                }

                PlayerCornerLayer(
                    players: engine.players,
                    currentPlayerIndex: engine.currentPlayerIndex,
                    awardFlight: awardFlight
                )
                    .padding(.top, proxy.safeAreaInsets.top + 58)
                    .padding(.bottom, proxy.safeAreaInsets.bottom + 14)
                    .padding(.horizontal, 10)

                if let awardFlight {
                    AwardFlightOverlay(playerIndex: awardFlight.playerIndex)
                        .id(awardFlight.id)
                }

                if engine.isGameComplete {
                    GameResultOverlay(
                        players: engine.players,
                        shareText: resultShareText,
                        onClose: onClose
                    )
                        .transition(.opacity.combined(with: .scale(scale: 1.04)))
                        .zIndex(20)
                }
            }
            .ignoresSafeArea()
        }
    }
}

private struct BoardBackground: View {
    var body: some View {
        ZStack {
            FliClipTheme.boardGreen
            LinearGradient(
                colors: [
                    FliClipTheme.boardGreen,
                    FliClipTheme.mintPop.opacity(0.42),
                    FliClipTheme.boardDeepGreen.opacity(0.20)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Circle()
                .fill(FliClipTheme.lemonSpark.opacity(0.16))
                .frame(width: 260)
                .offset(x: -130, y: -280)
            Circle()
                .fill(FliClipTheme.brandPink.opacity(0.12))
                .frame(width: 220)
                .offset(x: 160, y: 300)
        }
    }
}

private struct BoardTopBar: View {
    var players: [Player]
    var currentPlayerIndex: Int
    var message: String
    var onlineStatus: String?
    var onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Button(action: onClose) {
                    Image(systemName: "chevron.left")
                        .font(.headline.weight(.bold))
                        .frame(width: 36, height: 36)
                }
                .buttonStyle(.plain)
                .foregroundStyle(FliClipTheme.ink)
                .background(.white.opacity(0.72), in: Circle())

                Text(message)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(FliClipTheme.ink)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)

                Text(scoreText)
                    .font(.caption.monospacedDigit().weight(.bold))
                    .foregroundStyle(FliClipTheme.boardDeepGreen)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(.white.opacity(0.74), in: Capsule())
            }

            if let onlineStatus {
                Label(onlineStatus, systemImage: "dot.radiowaves.left.and.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(FliClipTheme.ink.opacity(0.72))
                    .lineLimit(1)
                    .minimumScaleFactor(0.74)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(.white.opacity(0.56), in: Capsule())
            }
        }
    }

    private var scoreText: String {
        players.map { "\($0.score)" }.joined(separator: " : ")
    }
}

private struct PlayerCornerLayer: View {
    var players: [Player]
    var currentPlayerIndex: Int
    var awardFlight: AwardFlight?

    var body: some View {
        VStack {
            HStack(alignment: .top) {
                corner(index: 0)
                Spacer()
                corner(index: 1)
            }

            Spacer()

            HStack(alignment: .bottom) {
                corner(index: 2)
                Spacer()
                corner(index: 3)
            }
        }
    }

    @ViewBuilder
    private func corner(index: Int) -> some View {
        if index < players.count {
            PlayerCornerBadge(
                player: players[index],
                index: index,
                isCurrent: index == currentPlayerIndex,
                isAwarding: awardFlight?.playerIndex == index
            )
        } else {
            Color.clear
                .frame(width: 64, height: 64)
        }
    }
}

private enum PlayerCornerLayout {
    static let horizontalPadding: CGFloat = 10
    static let topPaddingOffset: CGFloat = 58
    static let bottomPaddingOffset: CGFloat = 14
    static let iconSize: CGFloat = 58
    static let estimatedBadgeHeight: CGFloat = 84

    static func pictogramCenter(for index: Int, in size: CGSize, safeAreaInsets: EdgeInsets) -> CGPoint {
        let iconCenterX = horizontalPadding + iconSize / 2
        let topIconCenterY = safeAreaInsets.top + topPaddingOffset + iconSize / 2
        let bottomIconCenterY = size.height - safeAreaInsets.bottom - bottomPaddingOffset - estimatedBadgeHeight + iconSize / 2

        switch index {
        case 0:
            return CGPoint(x: iconCenterX, y: topIconCenterY)
        case 1:
            return CGPoint(x: size.width - iconCenterX, y: topIconCenterY)
        case 2:
            return CGPoint(x: iconCenterX, y: bottomIconCenterY)
        default:
            return CGPoint(x: size.width - iconCenterX, y: bottomIconCenterY)
        }
    }
}

private struct PlayerCornerBadge: View {
    var player: Player
    var index: Int
    var isCurrent: Bool
    var isAwarding: Bool

    @State private var displayedScore: Int?
    @State private var scoreBounce = false

    var body: some View {
        VStack(spacing: 2) {
            Image(assetName)
                .resizable()
                .scaledToFit()
                .frame(width: 58, height: 58)
                .opacity(player.isConnected ? 1 : 0.38)
                .background(.white.opacity(0.72), in: Circle())
                .overlay {
                    Circle()
                        .stroke(player.isConnected && isCurrent ? FliClipTheme.lemonSpark : .white.opacity(0.76), lineWidth: player.isConnected && isCurrent ? 3 : 1.5)
                }
                .shadow(color: FliClipTheme.ink.opacity(isCurrent ? 0.20 : 0.10), radius: isCurrent ? 10 : 5, y: isCurrent ? 5 : 2)

            HStack(spacing: 3) {
                Text(player.isConnected ? "\(displayedScore ?? player.score)" : AppText.t(ja: "退出", en: "Left"))
                    .font(.caption2.monospacedDigit().weight(.bold))
                    .contentTransition(.numericText())
                    .scaleEffect(scoreBounce || isAwarding ? 1.55 : 1)
                    .offset(y: scoreBounce || isAwarding ? -7 : 0)
                if player.isConnected {
                    Image(systemName: "rectangle.stack.fill")
                        .font(.caption2)
                }
            }
            .foregroundStyle(FliClipTheme.ink)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(.white.opacity(0.76), in: Capsule())
            .scaleEffect(scoreBounce || isAwarding ? 1.16 : 1)
            .animation(.spring(response: 0.28, dampingFraction: 0.36), value: scoreBounce)
            .animation(.spring(response: 0.30, dampingFraction: 0.42), value: isAwarding)
        }
        .onAppear {
            displayedScore = player.score
        }
        .onChange(of: player.score) { newScore in
            let oldScore = displayedScore ?? newScore
            animateScoreChange(from: oldScore, to: newScore)
        }
    }

    private var assetName: String {
        if player.isCPU {
            return "PictogramCPU"
        }
        switch index {
        case 0:
            return "PictogramHuman1"
        case 1:
            return "PictogramHuman2"
        case 2:
            return "PictogramHuman3"
        default:
            return "PictogramHuman4"
        }
    }

    private func animateScoreChange(from oldScore: Int, to newScore: Int) {
        guard newScore != oldScore else {
            return
        }

        displayedScore = oldScore
        withAnimation(.spring(response: 0.22, dampingFraction: 0.56)) {
            displayedScore = newScore
            scoreBounce = true
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.58)) {
                scoreBounce = false
            }
        }
    }
}

private struct DealingCardGrid: View {
    var cards: [GameCard]
    var dealID: UUID
    var disabled: Bool
    var onTap: (GameCard) -> Void

    var body: some View {
        GeometryReader { proxy in
            let columns = makeColumns(for: cards.count)
            let spacing: CGFloat = cards.count > 32 ? 5 : 8
            let isDense = cards.count > 32

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: spacing), count: columns), spacing: spacing) {
                ForEach(Array(cards.enumerated()), id: \.element.id) { index, card in
                    DealtCardButton(
                        card: card,
                        index: index,
                        dealID: dealID,
                        disabled: disabled,
                        onTap: onTap
                    )
                    .aspectRatio(0.70, contentMode: .fit)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            .padding(.horizontal, isDense ? 34 : 8)
            .padding(.vertical, isDense ? 46 : 6)
            .background(.white.opacity(0.30), in: RoundedRectangle(cornerRadius: 24))
            .overlay {
                RoundedRectangle(cornerRadius: 24)
                    .stroke(.white.opacity(0.36), lineWidth: 1)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
    }

    private func makeColumns(for count: Int) -> Int {
        switch count {
        case 0...8:
            return 4
        case 9...16:
            return 4
        case 17...24:
            return 6
        case 25...36:
            return 6
        default:
            return 6
        }
    }
}

private struct DealtCardButton: View {
    var card: GameCard
    var index: Int
    var dealID: UUID
    var disabled: Bool
    var onTap: (GameCard) -> Void

    @State private var appeared = false

    var body: some View {
        Button {
            onTap(card)
        } label: {
            CardFaceView(card: card)
        }
        .buttonStyle(.plain)
        .disabled(disabled || !card.isSelectable)
        .opacity(card.isMatched ? 0.18 : 1)
        .scaleEffect(appeared ? 1 : 0.42)
        .offset(y: appeared ? 0 : -520)
        .rotationEffect(.degrees(appeared ? 0 : Double((index % 7) - 3) * 7))
        .animation(.spring(response: 0.58, dampingFraction: 0.78).delay(Double(index) * 0.028), value: appeared)
        .onAppear {
            appeared = false
            DispatchQueue.main.async {
                appeared = true
            }
        }
        .onChange(of: dealID) { _ in
            appeared = false
            DispatchQueue.main.async {
                appeared = true
            }
        }
    }
}

private struct CardFaceView: View {
    var card: GameCard

    var body: some View {
        ZStack {
            if card.isFaceDown {
                Image("CardBack")
                    .resizable()
                    .scaledToFill()
            } else {
                RoundedRectangle(cornerRadius: 10)
                    .fill(FliClipTheme.cardSurface)
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(border, lineWidth: 2)
                VStack(spacing: 6) {
                    Image(systemName: iconName)
                        .font(.title3.weight(.bold))
                    Text(label)
                        .font(.caption2.weight(.bold))
                        .minimumScaleFactor(0.72)
                }
                .foregroundStyle(border)
                .padding(6)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .stroke(.white.opacity(0.92), lineWidth: 1.2)
        }
        .shadow(color: FliClipTheme.ink.opacity(card.isMatched ? 0 : 0.12), radius: 5, y: 3)
        .accessibilityLabel(accessibilityLabel)
    }

    private var border: Color {
        switch card.state {
        case .faceDown:
            return FliClipTheme.ink
        case .selected:
            return FliClipTheme.brandPink
        case .matched:
            return FliClipTheme.boardDeepGreen
        }
    }

    private var iconName: String {
        switch card.state {
        case .faceDown:
            return "rectangle.fill.on.rectangle.fill"
        case .selected:
            return "play.rectangle.fill"
        case .matched:
            return "checkmark.circle.fill"
        }
    }

    private var label: String {
        switch card.state {
        case .faceDown:
            return ""
        case let .selected(order):
            return "\(order)"
        case .matched:
            return ""
        }
    }

    private var accessibilityLabel: String {
        switch card.state {
        case .faceDown:
            return AppText.t(ja: "未選択カード", en: "Face-down card")
        case .selected:
            return AppText.t(ja: "\(card.source.kindLabel) の選択中カード", en: "Selected \(card.source.kindLabel) card")
        case .matched:
            return AppText.t(ja: "一致済みカード", en: "Matched card")
        }
    }
}

private struct AwardFlightOverlay: View {
    var playerIndex: Int

    @State private var animated = false
    @State private var faded = false

    var body: some View {
        GeometryReader { proxy in
            ForEach(0..<2, id: \.self) { cardIndex in
                FlyingAwardCard(
                    number: cardIndex + 1,
                    start: startPosition(in: proxy.size, cardIndex: cardIndex),
                    target: targetPosition(in: proxy, cardIndex: cardIndex),
                    animated: animated,
                    faded: faded
                )
                .animation(.spring(response: 0.78, dampingFraction: 0.78).delay(Double(cardIndex) * 0.08), value: animated)
            }
            .onAppear {
                FliClipChimePlayer.shared.play()
                withAnimation(.spring(response: 0.74, dampingFraction: 0.76)) {
                    animated = true
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.82) {
                    withAnimation(.easeOut(duration: 0.22)) {
                        faded = true
                    }
                }
            }
        }
        .allowsHitTesting(false)
    }

    private func startPosition(in size: CGSize, cardIndex: Int) -> CGPoint {
        CGPoint(
            x: size.width / 2 + (cardIndex == 0 ? -28 : 28),
            y: size.height / 2 + (cardIndex == 0 ? -8 : 8)
        )
    }

    private func targetPosition(in proxy: GeometryProxy, cardIndex: Int) -> CGPoint {
        let base = PlayerCornerLayout.pictogramCenter(
            for: playerIndex,
            in: proxy.size,
            safeAreaInsets: proxy.safeAreaInsets
        )
        let offset = cardIndex == 0 ? CGPoint(x: -10, y: -8) : CGPoint(x: 10, y: 8)
        return CGPoint(x: base.x + offset.x, y: base.y + offset.y)
    }
}

private struct FlyingAwardCard: View {
    var number: Int
    var start: CGPoint
    var target: CGPoint
    var animated: Bool
    var faded: Bool

    var body: some View {
        ZStack {
            Image("CardBack")
                .resizable()
                .scaledToFill()

            Text("\(number)")
                .font(.caption.monospacedDigit().weight(.heavy))
                .foregroundStyle(.white)
                .padding(5)
                .background(FliClipTheme.brandPink.opacity(0.88), in: Circle())
                .offset(x: -15, y: -23)
        }
        .frame(width: 52, height: 74)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .stroke(.white.opacity(0.92), lineWidth: 1.2)
        }
        .shadow(color: FliClipTheme.ink.opacity(0.24), radius: 8, y: 5)
        .position(animated ? target : start)
        .scaleEffect(animated ? 0.44 : 1.18)
        .rotationEffect(.degrees(animated ? (number == 1 ? -16 : 16) : (number == 1 ? -8 : 8)))
        .opacity(faded ? 0 : 1)
    }
}

private struct GameResultOverlay: View {
    var players: [Player]
    var shareText: String?
    var onClose: () -> Void

    @State private var animateFireworks = false
    @State private var showRanking = false

    var body: some View {
        ZStack {
            FliClipTheme.brandPink
                .ignoresSafeArea()

            FireworksLayer(animate: animateFireworks)
                .ignoresSafeArea()

            VStack(spacing: 22) {
                Spacer(minLength: 36)

                Image("SplashLogo")
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: 220)
                    .shadow(color: FliClipTheme.ink.opacity(0.18), radius: 18, y: 10)

                Text(AppText.t(ja: "結果発表", en: "Results"))
                    .font(.system(size: 34, weight: .heavy, design: .rounded))
                    .foregroundStyle(.white)
                    .shadow(color: FliClipTheme.ink.opacity(0.18), radius: 8, y: 4)

                VStack(spacing: 10) {
                    ForEach(Array(rankedPlayers.enumerated()), id: \.element.player.id) { index, entry in
                        ResultRankRow(rank: entry.rank, player: entry.player, originalIndex: entry.index)
                            .offset(y: showRanking ? 0 : 18)
                            .opacity(showRanking ? 1 : 0)
                            .animation(.spring(response: 0.44, dampingFraction: 0.84).delay(Double(index) * 0.08), value: showRanking)
                    }
                }
                .padding(14)
                .background(.white.opacity(0.86), in: RoundedRectangle(cornerRadius: 24))
                .padding(.horizontal, 22)

                VStack(spacing: 10) {
                    if let shareText {
                        ShareLink(item: shareText) {
                            Label(AppText.t(ja: "出題履歴を共有", en: "Share History"), systemImage: "square.and.arrow.up.fill")
                                .font(.headline)
                                .frame(maxWidth: .infinity)
                                .frame(height: 44)
                        }
                        .buttonStyle(FliClipFilledButtonStyle(color: FliClipTheme.lemonSpark))
                    }

                    Button(action: onClose) {
                        Label(AppText.t(ja: "ホームへ", en: "Home"), systemImage: "house.fill")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .frame(height: 48)
                    }
                    .buttonStyle(FliClipFilledButtonStyle(color: FliClipTheme.mintPop))
                }
                .padding(.horizontal, 44)

                Spacer(minLength: 28)
            }
        }
        .onAppear {
            withAnimation(.easeOut(duration: 0.75)) {
                animateFireworks = true
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                showRanking = true
            }
        }
    }

    private var rankedPlayers: [PlayerResultRank] {
        PlayerRanking.competitionRanks(for: players)
    }
}

struct PlayerResultRank: Hashable {
    var index: Int
    var player: Player
    var rank: Int
}

enum PlayerRanking {
    static func competitionRanks(for players: [Player]) -> [PlayerResultRank] {
        let sortedPlayers = players.enumerated()
            .map { (index: $0.offset, player: $0.element) }
            .sorted(by: { left, right in
                if left.player.score == right.player.score {
                    return left.index < right.index
                }
                return left.player.score > right.player.score
            })

        var rankedPlayers: [PlayerResultRank] = []
        var previousScore: Int?
        var currentRank = 0

        for (position, entry) in sortedPlayers.enumerated() {
            if previousScore != entry.player.score {
                currentRank = position + 1
                previousScore = entry.player.score
            }
            rankedPlayers.append(PlayerResultRank(index: entry.index, player: entry.player, rank: currentRank))
        }

        return rankedPlayers
    }
}

private struct ResultRankRow: View {
    var rank: Int
    var player: Player
    var originalIndex: Int

    var body: some View {
        HStack(spacing: 12) {
            Text(rankLabel)
                .font(.title3.monospacedDigit().weight(.heavy))
                .foregroundStyle(rankColor)
                .frame(width: 52, alignment: .leading)

            Image(assetName)
                .resizable()
                .scaledToFit()
                .frame(width: 42, height: 42)
                .background(FliClipTheme.homeBackground, in: Circle())

            Text(player.name)
                .font(.headline.weight(.bold))
                .foregroundStyle(FliClipTheme.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.72)

            Spacer()

            Text(AppText.t(ja: "\(player.score)組", en: "\(player.score) pairs"))
                .font(.callout.monospacedDigit().weight(.bold))
                .foregroundStyle(FliClipTheme.boardDeepGreen)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(.white.opacity(rank == 1 ? 0.92 : 0.62), in: RoundedRectangle(cornerRadius: 16))
    }

    private var rankLabel: String {
        switch rank {
        case 1:
            return AppText.t(ja: "1位", en: "1st")
        case 2:
            return AppText.t(ja: "2位", en: "2nd")
        case 3:
            return AppText.t(ja: "3位", en: "3rd")
        default:
            return AppText.t(ja: "\(rank)位", en: "\(rank)th")
        }
    }

    private var rankColor: Color {
        switch rank {
        case 1:
            return FliClipTheme.lemonSpark
        case 2:
            return FliClipTheme.softLilac
        default:
            return FliClipTheme.mintPop
        }
    }

    private var assetName: String {
        if player.isCPU {
            return "PictogramCPU"
        }
        switch originalIndex {
        case 0:
            return "PictogramHuman1"
        case 1:
            return "PictogramHuman2"
        case 2:
            return "PictogramHuman3"
        default:
            return "PictogramHuman4"
        }
    }
}

private struct FireworksLayer: View {
    var animate: Bool

    private let bursts: [CGPoint] = [
        CGPoint(x: 0.18, y: 0.22),
        CGPoint(x: 0.78, y: 0.18),
        CGPoint(x: 0.28, y: 0.70),
        CGPoint(x: 0.82, y: 0.66),
        CGPoint(x: 0.50, y: 0.36)
    ]

    var body: some View {
        GeometryReader { proxy in
            ForEach(Array(bursts.enumerated()), id: \.offset) { index, point in
                FireworkBurst(
                    color: colors[index % colors.count],
                    animate: animate
                )
                .frame(width: 150, height: 150)
                .position(x: proxy.size.width * point.x, y: proxy.size.height * point.y)
                .animation(.easeOut(duration: 0.86).delay(Double(index) * 0.12), value: animate)
            }
        }
        .allowsHitTesting(false)
    }

    private var colors: [Color] {
        [.white, FliClipTheme.lemonSpark, FliClipTheme.mintPop, FliClipTheme.softLilac]
    }
}

private struct FireworkBurst: View {
    var color: Color
    var animate: Bool

    var body: some View {
        ZStack {
            ForEach(0..<14, id: \.self) { index in
                Capsule()
                    .fill(color.opacity(animate ? 0.86 : 0))
                    .frame(width: 5, height: animate ? 24 : 5)
                    .offset(y: animate ? -58 : 0)
                    .rotationEffect(.degrees(Double(index) * (360 / 14)))
                    .scaleEffect(animate ? 1 : 0.2)
            }
            Circle()
                .fill(color.opacity(animate ? 0.22 : 0.65))
                .frame(width: animate ? 118 : 10, height: animate ? 118 : 10)
        }
        .opacity(animate ? 1 : 0)
    }
}

private extension GameCard {
    var isSelectable: Bool {
        if case .faceDown = state {
            return true
        }
        return false
    }

    var isFaceDown: Bool {
        if case .faceDown = state {
            return true
        }
        return false
    }

    var isMatched: Bool {
        if case .matched = state {
            return true
        }
        return false
    }
}
