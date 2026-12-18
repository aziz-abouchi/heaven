// Façade de compatibilité : le serveur TCP modulaire devient
// l'implémentation officielle de la signalisation Heaven.
pub const SignalingServer = @import("signaling/tcp_server.zig").TcpServer;
