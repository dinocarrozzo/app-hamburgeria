package it.hamburgeria.staff

import android.app.Application
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Notification
import android.content.ContentResolver
import android.media.AudioAttributes
import android.net.Uri
import android.os.Build

/**
 * Crea il canale delle notifiche "nuovo ordine" all'avvio del PROCESSO, quindi anche quando
 * è FCM a svegliare l'app in background: il canale esiste prima che arrivi la prima push.
 *
 * L'id `new_orders_v2` e il suono `new_order_alarm` devono coincidere con
 * supabase/functions/_shared/push_templates.ts (android.notification.channel_id / sound).
 * Attenzione: dopo la creazione Android non permette di cambiare suono o importanza di un
 * canale; per cambiarli serve un NUOVO id (e aggiornare push_templates.ts).
 *
 * Storia: `new_orders` (v1, USAGE_NOTIFICATION, suono breve) suonava troppo piano sul tablet
 * dello staff. Il v2 usa USAGE_ALARM (segue il volume della sveglia, più alto), suono di ~10 s
 * e vibrazione lunga. Il canale v1 NON viene cancellato: la cancellazione lascia in Impostazioni
 * la dicitura «N canali eliminati» e non porta vantaggi (il server non lo usa più; un FCM che
 * indicasse un canale inesistente ricadrebbe sul predefinito del manifest, cioè il v2).
 * Resta quindi inutilizzato; l'utente può disattivarlo a mano.
 */
class StaffApplication : Application() {
    override fun onCreate() {
        super.onCreate()
        createNewOrdersChannel()
    }

    private fun createNewOrdersChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return // canali da Android 8
        val manager = getSystemService(NotificationManager::class.java) ?: return
        // URI per NOME (raw/new_order_alarm), non per id numerico: Android salva l'URI del suono nel
        // canale e il canale non si può più cambiare; l'id numerico (R.raw.new_order_alarm) dipende
        // dalle altre risorse raw e può cambiare con un aggiornamento, lasciando i tablet già
        // installati con un suono sbagliato o muto. Il nome è stabile (res/raw/keep.xml impedisce
        // che la build di rilascio elimini la risorsa).
        val sound = Uri.parse(
            "${ContentResolver.SCHEME_ANDROID_RESOURCE}://$packageName/raw/new_order_alarm"
        )
        val audio = AudioAttributes.Builder()
            .setUsage(AudioAttributes.USAGE_ALARM)
            .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
            .build()
        // USAGE_ALARM: il suono segue il volume della SVEGLIA (di norma più alto di quello delle
        // notifiche). IMPORTANCE_MAX: Android lo tratta come HIGH (suono + avviso a comparsa).
        val channel = NotificationChannel(CHANNEL_ID, "Nuovi ordini (allarme)", NotificationManager.IMPORTANCE_MAX).apply {
            description = "Avvisi per i nuovi ordini e per gli ordini non ancora visti"
            setSound(sound, audio)
            enableVibration(true)
            vibrationPattern = longArrayOf(0, 800, 300, 800, 300, 800, 300, 1200)
            enableLights(true)
            lockscreenVisibility = Notification.VISIBILITY_PUBLIC
        }
        // Idempotente: se il canale esiste già Android aggiorna solo nome e descrizione.
        manager.createNotificationChannel(channel)
    }

    companion object {
        const val CHANNEL_ID = "new_orders_v2"
    }
}
