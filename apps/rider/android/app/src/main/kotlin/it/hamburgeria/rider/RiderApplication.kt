package it.hamburgeria.rider

import android.app.Application
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.ContentResolver
import android.media.AudioAttributes
import android.net.Uri
import android.os.Build

/**
 * Crea i canali delle notifiche all'avvio del PROCESSO, quindi anche quando è FCM a svegliare
 * l'app in background: i canali esistono prima che arrivi la prima push.
 *
 * Gli id e il suono devono coincidere con supabase/functions/_shared/push_templates.ts
 * (android.notification.channel_id / sound) e con AndroidManifest.xml:
 *  - `new_deliveries_v1` + suono `new_delivery_alarm_v1`: ALLARME «nuova consegna libera»
 *    (`delivery_available` e `delivery_waiting`), sirena continua di ~45 s a tre toni
 *    (1,8 / 2,4 / 3 kHz ogni 0,2 s), DIVERSA da quella dello staff (due toni);
 *  - `deliveries`: avvisi normali (`delivery_released`, `delivery_cancelled`), suono di sistema
 *    e canale predefinito di FCM;
 *  - `geolocator_channel_01` (Blocco D): notifica fissa del servizio in primo piano della
 *    posizione («Consegna in corso»). L'id è quello del plugin geolocator, che crea il canale con
 *    IMPORTANCE_NONE (notifica nascosta): creandolo PRIMA con IMPORTANCE_LOW la notifica resta
 *    visibile nella tendina, senza suono né vibrazione (decisions §34).
 * Dopo la creazione Android non permette di cambiare suono o importanza di un canale: per
 * cambiarli serve un NUOVO id (Kotlin, manifest, push_templates.ts, test) e i vecchi suoni
 * restano in res/raw e in res/raw/keep.xml.
 *
 * REQUISITI DA MANTENERE nelle versioni future: elenco in decisions §32 e README 9g; li verifica
 * apps/rider/test/android_channel_consistency_test.dart.
 */
class RiderApplication : Application() {
    override fun onCreate() {
        super.onCreate()
        createChannels()
    }

    private fun createChannels() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return // canali da Android 8
        val manager = getSystemService(NotificationManager::class.java) ?: return
        // URI per NOME (raw/new_delivery_alarm_v1), non per id numerico: Android salva l'URI nel
        // canale e il canale non si può più cambiare; l'id numerico dipende dalle altre risorse raw
        // e può cambiare con un aggiornamento. Il nome è stabile (res/raw/keep.xml impedisce che la
        // build di rilascio elimini la risorsa).
        val sound = Uri.parse(
            "${ContentResolver.SCHEME_ANDROID_RESOURCE}://$packageName/raw/new_delivery_alarm_v1"
        )
        val audio = AudioAttributes.Builder()
            .setUsage(AudioAttributes.USAGE_ALARM)
            .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
            .build()
        // USAGE_ALARM: segue il volume della SVEGLIA (di norma più alto di quello delle notifiche).
        // IMPORTANCE_MAX: Android lo tratta come HIGH (suono + avviso a comparsa).
        val alarm = NotificationChannel(ALARM_CHANNEL_ID, "Nuove consegne (allarme)", NotificationManager.IMPORTANCE_MAX).apply {
            description = "Sirena per le consegne libere, ripetuta finché nessuno la prende"
            setSound(sound, audio)
            enableVibration(true)
            vibrationPattern = VIBRATION_PATTERN
            enableLights(true)
            lockscreenVisibility = Notification.VISIBILITY_PUBLIC
        }
        val deliveries = NotificationChannel(DELIVERIES_CHANNEL_ID, "Avvisi consegne", NotificationManager.IMPORTANCE_HIGH).apply {
            description = "Consegna annullata o riassegnata dal locale"
            enableVibration(true)
        }
        val location = NotificationChannel(LOCATION_CHANNEL_ID, "Posizione durante la consegna", NotificationManager.IMPORTANCE_LOW).apply {
            description = "Notifica fissa mentre la posizione è condivisa con il locale"
            setSound(null, null)
            enableVibration(false)
            setShowBadge(false)
        }
        // Idempotente: se un canale esiste già Android aggiorna solo nome e descrizione.
        manager.createNotificationChannels(listOf(alarm, deliveries, location))
    }

    companion object {
        const val ALARM_CHANNEL_ID = "new_deliveries_v1"
        const val DELIVERIES_CHANNEL_ID = "deliveries"

        // Deve coincidere con GeolocatorLocationService.CHANNEL_ID del plugin geolocator_android.
        const val LOCATION_CHANNEL_ID = "geolocator_channel_01"

        // Vibrazione lunga e ripetitiva (~44 s, quanto la sirena): attesa 0, poi 40 volte
        // «600 ms acceso, 500 ms spento». Android la riproduce una volta per notifica.
        private const val VIBRATION_PULSES = 40
        val VIBRATION_PATTERN: LongArray = LongArray(1 + 2 * VIBRATION_PULSES) { i ->
            when {
                i == 0 -> 0L
                i % 2 == 1 -> 600L
                else -> 500L
            }
        }
    }
}
