import 'package:flutter/material.dart';
import '../recovery/recovery_hub_view.dart';
import '../widgets/common.dart';
import 'tutorial_view.dart';

const _faqs = [
  (
    'Publicaciones',
    '¿Qué puedo publicar?',
    'Publica objetos encontrados en ESCOM. Usa una descripción útil, fecha, zona y custodia. Evita fotos de credenciales legibles, teléfonos, boletas u otros datos personales. Si perdiste algo, empieza en Explorar.',
  ),
  (
    'Mis hallazgos',
    '¿Puedo corregir o retirar un hallazgo?',
    'En Perfil → Mis hallazgos encontrarás tus publicaciones. Puedes corregir datos mientras estén activas o retirarlas. Retirar cierra las solicitudes y conversaciones de esa publicación y elimina su foto; el historial de solicitudes se conserva.',
  ),
  (
    'Recuperación',
    '¿Cómo funciona «Creo que es mío»?',
    'Abre un hallazgo activo bajo custodia de un estudiante y envía características privadas que ayuden a reconocerlo. La evidencia solo la ven el solicitante y el encontrador. Consulta después la solicitud en Chats.',
  ),
  (
    'Verificación de propiedad',
    '¿Aceptar una solicitud acredita al propietario?',
    'No. La aceptación permite conversar. Comprueba características que no sean públicas y pide solo información necesaria para reconocer el objeto. No compartas contraseñas, códigos, datos bancarios ni fotografías de documentos completos.',
  ),
  (
    'Chats',
    '¿Quién puede leer el chat y por qué se cerró?',
    'El chat es privado para los dos participantes de una solicitud aceptada. Tras una devolución confirmada, ambos conservan la conversación en solo lectura. Si la solicitud se cancela, se rechaza, se retira el hallazgo, se declara Prefectura o alguien bloquea al otro, la conversación deja de mostrarse. Coordina una entrega en un lugar público y evita lugares aislados.',
  ),
  (
    'Devoluciones',
    '¿Cómo confirmo una entrega?',
    'Después de la entrega física, el encontrador toca «Confirmar que entregué» y el solicitante «Confirmar que recibí». Una sola confirmación no resuelve el hallazgo. Al confirmar ambos se cierran las demás solicitudes del objeto.',
  ),
  (
    'Prefectura',
    '¿Qué significa «Entrega declarada a Prefectura»?',
    'Es una declaración de quien publica, no una verificación digital de Prefectura. Consulta presencialmente al personal y aporta información que ayude a identificar el objeto. Verifica allí los horarios, ubicación de atención y requisitos vigentes. La app no ofrece chat ni confirma recepciones en nombre de Prefectura. La publicación sigue en Explorar durante 60 días desde la entrega; después solo la ve quien la publicó.',
  ),
  (
    'Notificaciones',
    '¿Recibo avisos con la app cerrada?',
    'Con la app abierta o en segundo plano, los avisos nuevos también aparecen como notificaciones del celular. Con la app cerrada no llegan: al volver a abrirla se recupera el historial. En Preferencias de avisos puedes apagar las notificaciones del celular o silenciar categorías para eventos futuros. Los eventos permanecen consultables, aunque no cuenten como avisos sin leer.',
  ),
  (
    'Seguridad',
    '¿Qué hago ante una conducta inapropiada?',
    'Abre la solicitud correspondiente y toca Bloquear participante. Se cierran sus solicitudes y conversaciones contigo, dejan de verse los mensajes y no podrá volver a contactarte. Si te sientes en riesgo, acude con el personal de ESCOM.',
  ),
];

class HelpCenterView extends StatelessWidget {
  const HelpCenterView({super.key});
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Centro de ayuda')),
    body: SafeArea(
      top: false,
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          ConstrainedContent(
            maxWidth: 720,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  '¿Cómo podemos orientarte?',
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
                const SizedBox(height: 12),
                const Text(
                  'Guía de uso de la aplicación. Consulta con el personal cualquier información oficial de ESCOM.',
                ),
                const SizedBox(height: 16),
                Card(
                  child: ListTile(
                    leading: const Icon(Icons.explore_outlined),
                    title: const Text('Ver tutorial'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => startSectionTutorial(context),
                  ),
                ),
                for (final (topic, question, answer) in _faqs)
                  Card(
                    child: ExpansionTile(
                      key: PageStorageKey(topic),
                      title: Text(topic),
                      subtitle: Text(question),
                      expandedCrossAxisAlignment: CrossAxisAlignment.start,
                      childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
                      children: [Text(answer)],
                    ),
                  ),
                const SizedBox(height: 16),
                const Text(
                  'Para bloquear a alguien, abre la solicitud y toca Bloquear participante.',
                ),
                OutlinedButton.icon(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const RecoveryHubView(),
                    ),
                  ),
                  icon: const Icon(Icons.block_outlined),
                  label: const Text('Ir a mis solicitudes'),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}
