/// What belongs to the Messages tab, never to the bell: a new message, a
/// missed call, being added to a group (they show in the conversations).
/// As PostgREST's `in` list.
const chatNotificationTypes = '(new_message,missed_call,group_added)';
