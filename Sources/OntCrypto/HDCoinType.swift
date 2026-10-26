import Foundation

/// Historical hardened coin indices exported by the pinned Go SDK.
/// These labels do not select a curve: Ontology HD remains P256.
public enum HDCoinType: UInt32, CaseIterable, Sendable {
    case bitcoin = 0x8000_0000
    case testnet = 0x8000_0001
    case litecoin = 0x8000_0002
    case dogecoin = 0x8000_0003
    case reddcoin = 0x8000_0004
    case dash = 0x8000_0005
    case peercoin = 0x8000_0006
    case namecoin = 0x8000_0007
    case feathercoin = 0x8000_0008
    case counterparty = 0x8000_0009
    case blackcoin = 0x8000_000a
    case nuShares = 0x8000_000b
    case nuBits = 0x8000_000c
    case mazacoin = 0x8000_000d
    case viacoin = 0x8000_000e
    case clearingHouse = 0x8000_000f
    case rubycoin = 0x8000_0010
    case groestlcoin = 0x8000_0011
    case digitalcoin = 0x8000_0012
    case cannacoin = 0x8000_0013
    case digiByte = 0x8000_0014
    case openAssets = 0x8000_0015
    case monacoin = 0x8000_0016
    case clams = 0x8000_0017
    case primecoin = 0x8000_0018
    case neoscoin = 0x8000_0019
    case jumbucks = 0x8000_001a
    case ziftrCoin = 0x8000_001b
    case vertcoin = 0x8000_001c
    case nxt = 0x8000_001d
    case burst = 0x8000_001e
    case monetaryUnit = 0x8000_001f
    case zoom = 0x8000_0020
    case vpnCoin = 0x8000_0021
    case canadaeCoin = 0x8000_0022
    case shadowCash = 0x8000_0023
    case parkByte = 0x8000_0024
    case pandacoin = 0x8000_0025
    case startCoin = 0x8000_0026
    case moin = 0x8000_0027
    case argentum = 0x8000_002D
    case globalCurrencyReserve = 0x8000_0031
    case novacoin = 0x8000_0032
    case asiacoin = 0x8000_0033
    case bitcoinDark = 0x8000_0034
    case dopecoin = 0x8000_0035
    case templecoin = 0x8000_0036
    case aib = 0x8000_0037
    case edrCoin = 0x8000_0038
    case syscoin = 0x8000_0039
    case solarcoin = 0x8000_003a
    case smileycoin = 0x8000_003b
    case ether = 0x8000_003c
    case etherClassic = 0x8000_003d
    case openChain = 0x8000_0040
    case okCash = 0x8000_0045
    case dogecoinDark = 0x8000_004d
    case electronicGulden = 0x8000_004e
    case clubCoin = 0x8000_004f
    case richCoin = 0x8000_0050
    case potcoin = 0x8000_0051
    case quarkcoin = 0x8000_0052
    case terracoin = 0x8000_0053
    case gridcoin = 0x8000_0054
    case auroracoin = 0x8000_0055
    case ixCoin = 0x8000_0056
    case gulden = 0x8000_0057
    case bitBean = 0x8000_0058
    case bata = 0x8000_0059
    case myriadcoin = 0x8000_005a
    case bitSend = 0x8000_005b
    case unobtanium = 0x8000_005c
    case masterTrader = 0x8000_005d
    case goldBlocks = 0x8000_005e
    case saham = 0x8000_005f
    case chronos = 0x8000_0060
    case ubiquoin = 0x8000_0061
    case evotion = 0x8000_0062
    case saveTheOcean = 0x8000_0063
    case bigUp = 0x8000_0064
    case gameCredits = 0x8000_0065
    case dollarcoins = 0x8000_0066
    case zayedcoin = 0x8000_0067
    case dubaicoin = 0x8000_0068
    case stratis = 0x8000_0069
    case shilling = 0x8000_006a
    case piggyCoin = 0x8000_0076
    case monero = 0x8000_0080
    case navCoin = 0x8000_0082
    case factomFactoids = 0x8000_0083
    case factomEntryCredits = 0x8000_0084
    case zcash = 0x8000_0085
    case lisk = 0x8000_0086
    case factomIdentity = 0x8000_0119

    public var coinIndex: UInt32 { rawValue & 0x7fff_ffff }
}

extension HDPath {
    public static func bip44(coin: HDCoinType, account: UInt32, chain: UInt32, address: UInt32) -> Self {
        bip44(coin: coin.rawValue, account: account, chain: chain, address: address)
    }
}
