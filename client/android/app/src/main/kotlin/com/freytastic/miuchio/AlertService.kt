package com.freytastic.miuchio

import com.google.firebase.messaging.FirebaseMessagingService
import com.google.firebase.messaging.RemoteMessage

class AlertService : FirebaseMessagingService() {
    override fun onMessageReceived(message: RemoteMessage) {
        message.data["type"]?.let { Alerts.show(this, it) }
    }
}
