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
 * L'id `new_orders` e il suono `new_order` devono coincidere con
 * supabase/functions/_shared/push_templates.ts (android.notification.channel_id / sound).
 * Attenzione: dopo la creazione Android non permette di cambiare suono o importanza di un
 * canale; per cambiarli serve un NUOVO id (e aggiornare push_templates.ts).
 */
class StaffApplication : Application() {
    override fun onCreate() {
        super.onCreate()
        createNewOrdersChannel()
    }

    private fun createNewOrdersChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return // canali da Android 8
        val manager = getSystemService(NotificationManager::class.java) ?: return
        // URI per NOME (raw/new_order), non per id numerico: Android salva l'URI del suono nel
        // canale e il canale non si può più cambiare; l'id numerico (R.raw.new_order) dipende
        // dalle altre risorse raw e può cambiare con un aggiornamento, lasciando i tablet già
        // installati con un suono sbagliato o muto. Il nome è stabile (res/raw/keep.xml impedisce
        // che la build di rilascio elimini la risorsa).
        val sound = Uri.parse(
            "${ContentResolver.SCHEME_ANDROID_RESOURCE}://$packageName/raw/new_order"
        )
        val audio = AudioAttributes.Builder()
            .setUsage(AudioAttributes.USAGE_NOTIFICATION)
            .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
            .build()
        // IMPORTANCE_MAX: Android lo tratta come HIGH (suono + avviso a comparsa).
        val channel = NotificationChannel(CHANNEL_ID, "Nuovi ordini", NotificationManager.IMPORTANCE_MAX).apply {
            description = "Avvisi per i nuovi ordini e per gli ordini non ancora visti"
            setSound(sound, audio)
            enableVibration(true)
            vibrationPattern = longArrayOf(0, 400, 200, 400, 200, 600)
            enableLights(true)
            lockscreenVisibility = Notification.VISIBILITY_PUBLIC
        }
        // Idempotente: se il canale esiste già Android aggiorna solo nome e descrizione.
        manager.createNotificationChannel(channel)
    }

    companion object {
        const val CHANNEL_ID = "new_orders"
    }
}
